// Paneless – Persisted settings and launch at login.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import ServiceManagement

let appDisplayName = "Paneless"
let appTagline = "Windows-like Window Snapping & Alt-Tab Features for Mac"

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var title: String {
            switch self {
            case .system: return "System"
            case .light: return "Light"
            case .dark: return "Dark"
            }
        }
        var symbol: String {
            switch self {
            case .system: return "circle.lefthalf.filled"
            case .light: return "sun.max.fill"
            case .dark: return "moon.fill"
            }
        }
    }

    enum AltTabTrigger: String, CaseIterable, Identifiable {
        case option, command, control
        var id: String { rawValue }
        var title: String {
            switch self {
            case .option: return "⌥ Option + Tab  (like Alt + Tab on Windows)"
            case .command: return "⌘ Command + Tab  (replaces the macOS app switcher)"
            case .control: return "⌃ Control + Tab"
            }
        }
        var flag: CGEventFlags {
            switch self {
            case .option: return .maskAlternate
            case .command: return .maskCommand
            case .control: return .maskControl
            }
        }
    }

    enum TopEdgeAction: String, CaseIterable, Identifiable {
        case maximize, thirds
        var id: String { rawValue }
        var title: String {
            switch self {
            case .maximize: return "Maximize"
            case .thirds: return "Thirds (left · center · right)"
            }
        }
    }

    enum RestoreSize: String, CaseIterable, Identifiable {
        case previous, p50, p60, p70, p80
        var id: String { rawValue }
        var title: String {
            switch self {
            case .previous: return "Previous size"
            case .p50: return "50 % of the screen"
            case .p60: return "60 % of the screen"
            case .p70: return "70 % of the screen"
            case .p80: return "80 % of the screen"
            }
        }
        /// Fraction of the screen used when no previous size is known (or a fixed size is chosen).
        var fraction: CGFloat {
            switch self {
            case .previous, .p70: return 0.7
            case .p50: return 0.5
            case .p60: return 0.6
            case .p80: return 0.8
            }
        }
    }

    enum ThumbnailSize: String, CaseIterable, Identifiable {
        case small, medium, large
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var width: CGFloat {
            switch self {
            case .small: return 160
            case .medium: return 220
            case .large: return 300
            }
        }
    }

    private enum Keys {
        static let appearance = "appearance"
        static let dragToSnap = "dragToSnapEnabled"
        static let altTabEnabled = "altTabEnabled"
        static let altTabTrigger = "altTabTrigger"
        static let altTabMinimized = "altTabIncludeMinimized"
        static let thumbnailSize = "altTabThumbnailSize"
        static let shortcuts = "shortcuts"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let hideDockIcon = "hideDockIconWhenClosed"
        static let snapAssist = "snapAssistEnabled"
        static let cycleWidths = "cycleWidthsEnabled"
        static let topEdge = "dragTopEdgeAction"
        static let maximizeCoversDock = "maximizeCoversDock"
        static let doubleClickMaximize = "doubleClickTitleBarMaximize"
        static let restoreSize = "unmaximizeSize"
    }

    /// Called after any setting changes (AppDelegate re-applies everything).
    var onChange: (() -> Void)?
    private let defaults = UserDefaults.standard

    @Published var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance); applyAppearance(); onChange?() }
    }
    @Published var dragToSnap: Bool {
        didSet { defaults.set(dragToSnap, forKey: Keys.dragToSnap); onChange?() }
    }
    @Published var altTabEnabled: Bool {
        didSet { defaults.set(altTabEnabled, forKey: Keys.altTabEnabled); onChange?() }
    }
    @Published var altTabTrigger: AltTabTrigger {
        didSet { defaults.set(altTabTrigger.rawValue, forKey: Keys.altTabTrigger); onChange?() }
    }
    @Published var altTabIncludeMinimized: Bool {
        didSet { defaults.set(altTabIncludeMinimized, forKey: Keys.altTabMinimized); onChange?() }
    }
    @Published var thumbnailSize: ThumbnailSize {
        didSet { defaults.set(thumbnailSize.rawValue, forKey: Keys.thumbnailSize); onChange?() }
    }
    @Published var snapAssist: Bool {
        didSet { defaults.set(snapAssist, forKey: Keys.snapAssist); onChange?() }
    }
    @Published var maximizeCoversDock: Bool {
        didSet { defaults.set(maximizeCoversDock, forKey: Keys.maximizeCoversDock); onChange?() }
    }
    @Published var doubleClickMaximize: Bool {
        didSet { defaults.set(doubleClickMaximize, forKey: Keys.doubleClickMaximize); onChange?() }
    }
    @Published var restoreSize: RestoreSize {
        didSet { defaults.set(restoreSize.rawValue, forKey: Keys.restoreSize); onChange?() }
    }
    @Published var topEdge: TopEdgeAction {
        didSet { defaults.set(topEdge.rawValue, forKey: Keys.topEdge); onChange?() }
    }
    @Published var cycleWidths: Bool {
        didSet { defaults.set(cycleWidths, forKey: Keys.cycleWidths); onChange?() }
    }
    @Published var hideDockIconWhenClosed: Bool {
        didSet { defaults.set(hideDockIconWhenClosed, forKey: Keys.hideDockIcon); onChange?() }
    }
    @Published var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon); onChange?() }
    }
    @Published private(set) var shortcuts: [SnapAction: Shortcut]

    /// Which action's shortcut is currently being recorded (global hotkeys are paused meanwhile).
    @Published var recordingAction: SnapAction? = nil {
        didSet { onChange?() }
    }
    /// Shortcuts that could not be registered (taken by macOS or another app).
    @Published var failedShortcuts: Set<SnapAction> = []

    var isRecordingShortcut: Bool { recordingAction != nil }

    private init() {
        let d = UserDefaults.standard
        appearance = Appearance(rawValue: d.string(forKey: Keys.appearance) ?? "") ?? .system
        dragToSnap = d.object(forKey: Keys.dragToSnap) as? Bool ?? true
        altTabEnabled = d.object(forKey: Keys.altTabEnabled) as? Bool ?? true
        altTabTrigger = AltTabTrigger(rawValue: d.string(forKey: Keys.altTabTrigger) ?? "") ?? .option
        altTabIncludeMinimized = d.object(forKey: Keys.altTabMinimized) as? Bool ?? true
        showMenuBarIcon = d.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        hideDockIconWhenClosed = d.object(forKey: Keys.hideDockIcon) as? Bool ?? true
        snapAssist = d.object(forKey: Keys.snapAssist) as? Bool ?? true
        cycleWidths = d.object(forKey: Keys.cycleWidths) as? Bool ?? true
        maximizeCoversDock = d.object(forKey: Keys.maximizeCoversDock) as? Bool ?? true
        doubleClickMaximize = d.object(forKey: Keys.doubleClickMaximize) as? Bool ?? true
        restoreSize = RestoreSize(rawValue: d.string(forKey: Keys.restoreSize) ?? "") ?? .previous
        topEdge = TopEdgeAction(rawValue: d.string(forKey: Keys.topEdge) ?? "") ?? .maximize
        thumbnailSize = ThumbnailSize(rawValue: d.string(forKey: Keys.thumbnailSize) ?? "") ?? .medium

        var loaded: [SnapAction: Shortcut] = [:]
        let stored = d.dictionary(forKey: Keys.shortcuts) as? [String: [Int]] ?? [:]
        for action in SnapAction.allCases {
            if let arr = stored[action.storageKey] {
                if arr.count == 2 { loaded[action] = Shortcut(arr[0], arr[1]) } // empty array = cleared
            } else {
                loaded[action] = action.defaultShortcut
            }
        }
        shortcuts = loaded
    }

    func setShortcut(_ shortcut: Shortcut?, for action: SnapAction) {
        var map = shortcuts
        if let shortcut {
            for (other, s) in map where s == shortcut && other != action { map[other] = nil }
            map[action] = shortcut
        } else {
            map[action] = nil
        }
        shortcuts = map
        persistShortcuts()
        onChange?()
    }

    func resetShortcuts() {
        var map: [SnapAction: Shortcut] = [:]
        for a in SnapAction.allCases { map[a] = a.defaultShortcut }
        shortcuts = map
        persistShortcuts()
        onChange?()
    }

    private func persistShortcuts() {
        var dict: [String: [Int]] = [:]
        for a in SnapAction.allCases {
            if let s = shortcuts[a] { dict[a.storageKey] = [Int(s.keyCode), Int(s.modifiers)] } else { dict[a.storageKey] = [] }
        }
        defaults.set(dict, forKey: Keys.shortcuts)
    }

    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - Launch at login (SMAppService)

@MainActor
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var needsApproval: Bool { status == .requiresApproval }
    /// Registered (possibly still waiting for approval in System Settings).
    static var isRegistered: Bool { isEnabled || needsApproval }

    /// Returns an error message, or nil on success.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                if needsApproval { SMAppService.openSystemSettingsLoginItems() }
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
