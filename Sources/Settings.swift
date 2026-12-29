// Paneless – Persisted settings and launch at login.
// https://github.com/0xUP3K0/paneless · MIT License

import Carbon.HIToolbox
import Cocoa
import ServiceManagement

let appDisplayName = "Paneless"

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

    /// The only keys the screenshot can use – a free choice could leave it without a shortcut
    /// (or on keys macOS grabs first), with no way to record a new one.
    enum ScreenshotKeys: String, CaseIterable, Identifiable {
        case commandShiftS, optionShiftS, commandShift4
        var id: String { rawValue }
        var title: String {
            switch self {
            case .commandShiftS: return "⌘ Command + ⇧ Shift + S  (replaces macOS' screenshot menu)"
            case .optionShiftS: return "⌥ Option + ⇧ Shift + S"
            case .commandShift4: return "⌘ Command + ⇧ Shift + 4  (replaces macOS' area screenshot)"
            }
        }
        var shortcut: Shortcut {
            switch self {
            case .commandShiftS: return Shortcut(kVK_ANSI_S, cmdKey | shiftKey)
            case .optionShiftS: return Shortcut(kVK_ANSI_S, optionKey | shiftKey)
            case .commandShift4: return Shortcut(kVK_ANSI_4, cmdKey | shiftKey)
            }
        }
        init(_ shortcut: Shortcut?) {
            self = ScreenshotKeys.allCases.first { $0.shortcut == shortcut } ?? .commandShiftS
        }
    }

    enum RestoreSize: String, CaseIterable, Identifiable {
        case previous, p50, p60, p70, p80
        var id: String { rawValue }
        var title: String {
            switch self {
            case .previous: return "Previous size (if it was smaller)"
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

    /// Alt-Tab preview width (points) and app icon size – adjustable in Settings and live in the switcher.
    static let thumbnailWidthRange: ClosedRange<Double> = 140...440
    static let iconSizeRange: ClosedRange<Double> = 16...64

    private enum Keys {
        static let appearance = "appearance"
        static let dragToSnap = "dragToSnapEnabled"
        static let altTabEnabled = "altTabEnabled"
        static let altTabTrigger = "altTabTrigger"
        static let altTabMinimized = "altTabIncludeMinimized"
        static let altTabAllSpaces = "altTabAllDesktops"
        static let oldThumbnailSize = "altTabThumbnailSize"
        static let thumbnailWidth = "altTabThumbnailWidth"
        static let iconSize = "altTabIconSize"
        static let shortcuts = "shortcuts"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let hideDockIcon = "hideDockIconWhenClosed"
        static let snapAssist = "snapAssistEnabled"
        static let cycleWidths = "cycleWidthsEnabled"
        static let snapLayouts = "snapLayoutsEnabled"
        static let zoomButtonLayouts = "zoomButtonSnapLayouts"
        static let dockClickMinimizes = "dockClickMinimizes"
        static let windowGap = "windowGap"
        static let dockPreviews = "dockPreviews"
        static let aeroShake = "aeroShake"
        static let windowsScreenshot = "windowsScreenshot"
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
    @Published var altTabAllSpaces: Bool {
        didSet { defaults.set(altTabAllSpaces, forKey: Keys.altTabAllSpaces) }
    }
    @Published var altTabIncludeMinimized: Bool {
        didSet { defaults.set(altTabIncludeMinimized, forKey: Keys.altTabMinimized); onChange?() }
    }
    @Published var thumbnailWidth: Double {
        didSet { defaults.set(thumbnailWidth, forKey: Keys.thumbnailWidth) } // no re-apply needed
    }
    @Published var iconSize: Double {
        didSet { defaults.set(iconSize, forKey: Keys.iconSize) }
    }
    @Published var snapAssist: Bool {
        didSet { defaults.set(snapAssist, forKey: Keys.snapAssist); onChange?() }
    }
    @Published var doubleClickMaximize: Bool {
        didSet { defaults.set(doubleClickMaximize, forKey: Keys.doubleClickMaximize); onChange?() }
    }
    @Published var restoreSize: RestoreSize {
        didSet { defaults.set(restoreSize.rawValue, forKey: Keys.restoreSize); onChange?() }
    }
    @Published var snapLayouts: Bool {
        didSet { defaults.set(snapLayouts, forKey: Keys.snapLayouts) }
    }
    /// Snap Layouts flyout when hovering a window's green (zoom) button, like Windows 11's maximize button.
    @Published var zoomButtonLayouts: Bool {
        didSet { defaults.set(zoomButtonLayouts, forKey: Keys.zoomButtonLayouts); onChange?() }
    }
    /// Clicking the Dock icon of the active app minimizes it; clicking again restores its windows.
    @Published var dockClickMinimizes: Bool {
        didSet { defaults.set(dockClickMinimizes, forKey: Keys.dockClickMinimizes); onChange?() }
    }
    /// Space between snapped windows and around the screen edge, in points (0 = none).
    @Published var windowGap: Double {
        didSet { defaults.set(windowGap, forKey: Keys.windowGap) }
    }
    static let windowGapRange: ClosedRange<Double> = 0...20
    /// Window thumbnails when pointing at a Dock icon.
    @Published var dockPreviews: Bool {
        didSet { defaults.set(dockPreviews, forKey: Keys.dockPreviews); onChange?() }
    }
    /// Shake a window while dragging it to minimize all others (shake again to bring them back).
    @Published var aeroShake: Bool {
        didSet { defaults.set(aeroShake, forKey: Keys.aeroShake); onChange?() }
    }
    /// Windows-style screenshot (like Win+Shift+S): the screen freezes, you select an area,
    /// and only that area is kept – copied to the clipboard and saved as a file.
    @Published var windowsScreenshot: Bool {
        didSet { defaults.set(windowsScreenshot, forKey: Keys.windowsScreenshot); onChange?() }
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
        altTabAllSpaces = d.object(forKey: Keys.altTabAllSpaces) as? Bool ?? true
        showMenuBarIcon = d.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        hideDockIconWhenClosed = d.object(forKey: Keys.hideDockIcon) as? Bool ?? true
        snapAssist = d.object(forKey: Keys.snapAssist) as? Bool ?? true
        cycleWidths = d.object(forKey: Keys.cycleWidths) as? Bool ?? true
        doubleClickMaximize = d.object(forKey: Keys.doubleClickMaximize) as? Bool ?? true
        restoreSize = RestoreSize(rawValue: d.string(forKey: Keys.restoreSize) ?? "") ?? .p70
        snapLayouts = d.object(forKey: Keys.snapLayouts) as? Bool ?? true
        zoomButtonLayouts = d.object(forKey: Keys.zoomButtonLayouts) as? Bool ?? true
        dockClickMinimizes = d.object(forKey: Keys.dockClickMinimizes) as? Bool ?? true
        windowGap = (d.object(forKey: Keys.windowGap) as? Double ?? 0).clamped(to: AppSettings.windowGapRange)
        dockPreviews = d.object(forKey: Keys.dockPreviews) as? Bool ?? true
        aeroShake = d.object(forKey: Keys.aeroShake) as? Bool ?? true
        windowsScreenshot = d.object(forKey: Keys.windowsScreenshot) as? Bool ?? true
        let legacyWidth: Double = ["small": 160, "medium": 220, "large": 300][d.string(forKey: Keys.oldThumbnailSize) ?? ""] ?? 240
        thumbnailWidth = (d.object(forKey: Keys.thumbnailWidth) as? Double ?? legacyWidth)
            .clamped(to: AppSettings.thumbnailWidthRange)
        iconSize = (d.object(forKey: Keys.iconSize) as? Double ?? 28).clamped(to: AppSettings.iconSizeRange)

        var loaded: [SnapAction: Shortcut] = [:]
        let stored = d.dictionary(forKey: Keys.shortcuts) as? [String: [Int]] ?? [:]
        for action in SnapAction.allCases {
            if let arr = stored[action.storageKey] {
                if arr.count == 2 { loaded[action] = Shortcut(arr[0], arr[1]) } // empty array = cleared
            } else {
                loaded[action] = action.defaultShortcut
            }
        }
        // The screenshot always has one of its fixed choices (older builds allowed any keys or none).
        let shot = ScreenshotKeys(loaded[.screenshot]).shortcut
        for (a, sc) in loaded where sc == shot && a != .screenshot { loaded[a] = nil }
        loaded[.screenshot] = shot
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
        // The screenshot's keys are chosen in the Screenshot tab, not in the Shortcuts tab.
        let shot = ScreenshotKeys(shortcuts[.screenshot]).shortcut
        for (a, sc) in map where sc == shot && a != .screenshot { map[a] = nil }
        map[.screenshot] = shot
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

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
