// Paneless – Snap Assist: fill the remaining space with another window.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import SwiftUI
import Carbon.HIToolbox

// MARK: - Snap Assist (like Windows: after snapping, pick a window for the remaining space)

@MainActor
final class SnapAssistModel: ObservableObject {
    @Published var items: [WindowInfo] = []
    @Published var thumbnails: [CGWindowID: NSImage] = [:]
    @Published var selected: Int = 0
    @Published var tileWidth: CGFloat = 220
    @Published var columns: Int = 1
    @Published var title: String = "Choose a window for this area"
    var onPick: ((Int) -> Void)?
    var onDismiss: (() -> Void)?

    func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        selected = ((selected + delta) % items.count + items.count) % items.count
    }
}

@MainActor
struct SnapAssistView: View {
    @ObservedObject var model: SnapAssistModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.title).font(.headline)
                Spacer()
                Text("Click or ↩ to snap · Esc to dismiss").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(model.tileWidth + 16), spacing: 12),
                                         count: max(model.columns, 1)),
                          spacing: 12) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { idx, item in
                        WindowTile(item: item, thumbnail: model.thumbnails[item.id],
                                   width: model.tileWidth, selected: idx == model.selected)
                            .onHover { inside in if inside { model.selected = idx } }
                            .onTapGesture { model.onPick?(idx) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                VisualEffectBackground()
                Color.accentColor.opacity(0.22)   // same blue frosted look as the snap preview
            })
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.accentColor.opacity(0.9), lineWidth: 3))
        .contentShape(Rectangle())
        .onTapGesture { model.onDismiss?() } // click on empty space dismisses
    }
}

/// A panel that can take keyboard focus without activating our app.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class SnapAssist {
    static let shared = SnapAssist()

    private let model = SnapAssistModel()
    private var panel: KeyablePanel?
    private var hosting: FirstMouseHostingView<SnapAssistView>?
    private var monitors: [Any] = []
    private var pending: DispatchWorkItem?
    private var screen: NSScreen?
    private var session = 0
    /// Areas still to fill – the first one is offered right now.
    private var remaining: [SnapAction] = []
    private var totalZones = 0
    /// Windows already placed in this round (not offered again).
    private var placed: Set<CGWindowID> = []
    private var pendingVisible: [WindowInfo] = []

    private init() {
        model.onPick = { idx in SnapAssist.shared.pick(idx, viaMouse: true) }
        model.onDismiss = { SnapAssist.shared.dismiss() }
    }

    static func complement(of action: SnapAction) -> SnapAction? {
        switch action {
        case .leftHalf: return .rightHalf
        case .rightHalf: return .leftHalf
        case .leftThird: return .rightTwoThirds
        case .rightThird: return .leftTwoThirds
        case .leftTwoThirds: return .rightThird
        case .rightTwoThirds: return .leftThird
        default: return nil
        }
    }

    /// After a keyboard or screen-edge snap: offer a window for the rest of the screen.
    func offer(after action: SnapAction, window: AXUIElement, screen: NSScreen) {
        guard let comp = SnapAssist.complement(of: action) else { dismiss(); return }
        offer(zones: [comp], placedWindow: WindowEnumerator.windowID(of: window), screen: screen)
    }

    /// After a Snap Layouts drop (or any snap): fill the given areas one after another.
    func offer(zones: [SnapAction], placedWindow: CGWindowID?, screen: NSScreen) {
        dismiss()
        guard AppSettings.shared.snapAssist, !zones.isEmpty else { return }
        remaining = zones
        totalZones = zones.count
        placed = placedWindow.map { [$0] } ?? []
        self.screen = screen
        showNext(delay: 0.15)
    }

    private func showNext(delay: TimeInterval) {
        guard let zone = remaining.first, let scr = screen,
              let area = Geometry.rect(for: zone, in: Geometry.usableFrame(scr), current: .zero) else {
            dismiss()
            return
        }
        session += 1
        let current = session
        let exclude = placed
        // All open windows on this desktop (ours included) …
        let visible = WindowEnumerator.onScreenWindows().filter { !exclude.contains($0.id) }
        pendingVisible = visible
        // … plus minimized ones (looked up in the background, accessibility can be slow).
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .map { ($0.processIdentifier, $0.localizedName ?? "") }
        let known = Set(visible.map(\.id)).union(exclude)
        let start = DispatchTime.now() + delay
        DispatchQueue.global(qos: .userInteractive).async {
            let minimized = WindowEnumerator.minimizedWindows(apps: apps, excluding: known)
            DispatchQueue.main.asyncAfter(deadline: start) {
                MainActor.assumeIsolated {
                    let s = SnapAssist.shared
                    guard s.session == current else { return }
                    let withIcons = minimized.map { info in
                        WindowInfo(id: info.id, pid: info.pid, appName: info.appName, title: info.title,
                                   frame: info.frame, icon: NSRunningApplication(processIdentifier: info.pid)?.icon,
                                   isMinimized: true, axWindow: info.axWindow)
                    }
                    let candidates = s.pendingVisible + withIcons
                    guard !candidates.isEmpty else { s.dismiss(); return }
                    s.present(candidates: candidates, area: area)
                }
            }
        }
    }

    private func present(candidates: [WindowInfo], area: CGRect) {
        let frame = Geometry.flip(area).insetBy(dx: 8, dy: 8)
        let step = totalZones - remaining.count + 1
        model.title = totalZones > 1 ? "Choose a window for this area (\(step) of \(totalZones))"
                                     : "Choose a window for this area"

        // Layout: as many ~240pt tiles per row as fit.
        let inner = frame.width - 32
        let cols = max(1, min(candidates.count, Int((inner + 12) / (240 + 16 + 12))))
        let tile = min(280, (inner - CGFloat(cols - 1) * 12) / CGFloat(cols) - 16)
        model.columns = cols
        model.tileWidth = max(110, tile.rounded(.down))
        model.items = candidates
        model.selected = 0
        model.thumbnails = ThumbnailProvider.shared.cached(for: candidates.map(\.id))

        let current = session
        ThumbnailProvider.shared.capture(ids: candidates.filter { !$0.isMinimized }.map(\.id),
                                         tileWidth: model.tileWidth, update: { id, image in
            let s = SnapAssist.shared
            guard s.session == current else { return }
            s.model.thumbnails[id] = image
        })

        if panel == nil {
            let p = KeyablePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.becomesKeyOnlyIfNeeded = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            let h = FirstMouseHostingView(rootView: SnapAssistView(model: model))
            p.contentView = h
            panel = p
            hosting = h
        }
        guard let p = panel else { return }
        p.setFrame(frame, display: true)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            p.animator().alphaValue = 1
        }
        installMonitors()
    }

    private func installMonitors() {
        removeMonitors()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            let consumed = MainActor.assumeIsolated { SnapAssist.shared.handleKey(event) }
            return consumed ? nil : event
        }) { monitors.append(m) }
        // Clicking anywhere outside the panel dismisses it.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { SnapAssist.shared.dismissIfClickOutside() }
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard panel?.isVisible == true else { return false }
        switch Int(event.keyCode) {
        case kVK_Escape: dismiss()
        case kVK_LeftArrow: model.step(-1)
        case kVK_RightArrow, kVK_Tab: model.step(1)
        case kVK_UpArrow: model.step(-model.columns)
        case kVK_DownArrow: model.step(model.columns)
        case kVK_Return, kVK_Space: pick(model.selected, viaMouse: false)
        default: return false
        }
        return true
    }

    private func dismissIfClickOutside() {
        guard let p = panel, p.isVisible else { return }
        if !p.frame.contains(NSEvent.mouseLocation) { dismiss() }
    }

    private func pick(_ idx: Int, viaMouse: Bool) {
        guard model.items.indices.contains(idx), let zone = remaining.first, let scr = screen else {
            dismiss()
            return
        }
        let info = model.items[idx]
        hidePanel()
        placed.insert(info.id)
        remaining.removeFirst()
        place(info, in: zone, screen: scr, flash: viaMouse)
        if remaining.isEmpty {
            dismiss()
        } else {
            showNext(delay: info.isMinimized ? 0.5 : 0.25)
        }
    }

    /// Snaps the chosen window into the area and brings it to the front.
    private func place(_ info: WindowInfo, in zone: SnapAction, screen scr: NSScreen, flash: Bool) {
        if info.pid == getpid() {
            guard let w = NSApp.windows.first(where: { $0.windowNumber == Int(info.id) }) else { return }
            if w.isMiniaturized { w.deminiaturize(nil) }
            WindowManager.shared.snapOwnWindow(w, action: zone, screen: scr, before: Geometry.flip(w.frame))
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
            return
        }
        guard let ax = WindowFocuser.axWindow(for: info) else { NSSound.beep(); return }
        var focused = info
        focused.axWindow = ax
        if info.isMinimized {
            AXUIElementSetAttributeValue(ax, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    WindowManager.shared.perform(zone, on: ax, screen: scr, offerAssist: false, flash: flash)
                    WindowFocuser.focus(focused)
                }
            }
        } else {
            WindowManager.shared.perform(zone, on: ax, screen: scr, offerAssist: false, flash: flash)
            WindowFocuser.focus(focused)
        }
    }

    private func hidePanel() {
        pending?.cancel()
        pending = nil
        removeMonitors()
        panel?.orderOut(nil)
    }

    func dismiss() {
        hidePanel()
        session += 1
        remaining = []
        placed = []
    }
}
