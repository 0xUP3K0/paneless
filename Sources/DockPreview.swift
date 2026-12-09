// Paneless – window previews on the Dock: point at a Dock icon to see the app's windows, like the
// Windows taskbar. Click a preview to switch to it; close or minimize it from its preview.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import SwiftUI

/// A Dock icon under the cursor (looked up in the background).
private struct DockIconHit: Sendable {
    let bundleURL: URL
    let frameAX: CGRect     // the icon, top-left based
}

// MARK: - Layout (panel-local, top-left based)

struct DockPreviewLayout {
    static let pad: CGFloat = 10
    static let header: CGFloat = 22
    static let gap: CGFloat = 10
    static let titleH: CGFloat = 18
    static let button: CGFloat = 24

    let tileWidth: CGFloat
    let count: Int

    var thumbHeight: CGFloat { (tileWidth * 0.62).rounded() }
    var tileHeight: CGFloat { thumbHeight + 6 + Self.titleH }
    var size: CGSize {
        CGSize(width: Self.pad * 2 + CGFloat(count) * tileWidth + CGFloat(max(count - 1, 0)) * Self.gap,
               height: Self.pad * 2 + Self.header + tileHeight)
    }

    func tile(_ i: Int) -> CGRect {
        CGRect(x: Self.pad + CGFloat(i) * (tileWidth + Self.gap), y: Self.pad + Self.header,
               width: tileWidth, height: tileHeight)
    }
    func closeButton(_ i: Int) -> CGRect {
        let t = tile(i)
        return CGRect(x: t.maxX - Self.button - 5, y: t.minY + 5, width: Self.button, height: Self.button)
    }
    func minimizeButton(_ i: Int) -> CGRect {
        closeButton(i).offsetBy(dx: -(Self.button + 6), dy: 0)
    }

    /// Fits the previews on the screen: up to 200 pt each, down to 110 pt with many windows.
    static func fitting(count: Int, screenWidth: CGFloat) -> DockPreviewLayout {
        let available = screenWidth * 0.9 - pad * 2 - CGFloat(max(count - 1, 0)) * gap
        let w = min(200, max(110, (available / CGFloat(max(count, 1))).rounded(.down)))
        return DockPreviewLayout(tileWidth: w, count: count)
    }
}

enum DockPreviewTarget: Equatable {
    case tile(Int)
    case close(Int)
    case minimize(Int)

    var index: Int {
        switch self { case .tile(let i), .close(let i), .minimize(let i): return i }
    }
}

@MainActor
final class DockPreviewModel: ObservableObject {
    @Published var appName = ""
    @Published var items: [WindowInfo] = []
    @Published var thumbnails: [CGWindowID: NSImage] = [:]
    @Published var hovered: DockPreviewTarget?
    @Published var layout = DockPreviewLayout(tileWidth: 200, count: 0)
}

// MARK: - View

struct DockPreviewView: View {
    @ObservedObject var model: DockPreviewModel

    var body: some View {
        let L = model.layout
        ZStack(alignment: .topLeading) {
            Text(model.appName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: L.size.width - DockPreviewLayout.pad * 2, height: DockPreviewLayout.header, alignment: .leading)
                .offset(x: DockPreviewLayout.pad + 2, y: DockPreviewLayout.pad - 4)

            ForEach(Array(model.items.enumerated()), id: \.element.id) { i, item in
                tile(item, index: i, layout: L)
            }
        }
        .frame(width: L.size.width, height: L.size.height, alignment: .topLeading)
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.15), lineWidth: 1))
        .animation(.easeOut(duration: 0.08), value: model.hovered)
    }

    @ViewBuilder
    private func tile(_ item: WindowInfo, index i: Int, layout L: DockPreviewLayout) -> some View {
        let t = L.tile(i)
        let hot = model.hovered?.index == i
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hot ? Color.accentColor.opacity(0.28) : Color.clear)
                .frame(width: t.width + 8, height: t.height + 8)
                .offset(x: -4, y: -4)

            Group {
                if let img = model.thumbnails[item.id] {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                } else if let icon = item.icon {
                    Image(nsImage: icon).resizable().frame(width: L.thumbHeight * 0.6, height: L.thumbHeight * 0.6)
                }
            }
            .opacity(item.isMinimized ? 0.55 : 1)
            .frame(width: t.width, height: L.thumbHeight)

            Text(item.displayTitle)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: t.width, height: DockPreviewLayout.titleH)
                .offset(y: L.thumbHeight + 6)

            if hot {
                if !item.isMinimized {
                    circleButton("minus", hot: model.hovered == .minimize(i))
                        .offset(x: L.minimizeButton(i).minX - t.minX, y: L.minimizeButton(i).minY - t.minY)
                }
                circleButton("xmark", hot: model.hovered == .close(i))
                    .offset(x: L.closeButton(i).minX - t.minX, y: L.closeButton(i).minY - t.minY)
            }
        }
        .frame(width: t.width, height: t.height, alignment: .topLeading)
        .offset(x: t.minX, y: t.minY)
    }

    /// Clearly visible on any thumbnail: solid dark circle, white ring and symbol, shadow;
    /// red (close) or blue (minimize) under the mouse.
    private func circleButton(_ symbol: String, hot: Bool) -> some View {
        ZStack {
            Circle().fill(hot ? (symbol == "xmark" ? Color.red : Color.accentColor) : Color(white: 0.12).opacity(0.92))
            Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5)
            Image(systemName: symbol).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
        }
        .frame(width: DockPreviewLayout.button, height: DockPreviewLayout.button)
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
        .scaleEffect(hot ? 1.12 : 1)
    }
}

// MARK: - Controller

@MainActor
final class DockPreview {
    static let shared = DockPreview()

    private let model = DockPreviewModel()
    private var panel: NSPanel?
    private var timer: Timer?
    private var localClick: Any?
    private var globalClick: Any?
    private static let axQueue = DispatchQueue(label: "paneless.dockpreview", qos: .userInteractive)

    // Hover detection
    private var lastPoint = CGPoint(x: -1, y: -1)
    private var stillSince = Date()
    private var testedPoint: CGPoint?
    private var lookupInFlight = false
    private var lookupID = 0

    // While visible
    private var pid: pid_t = 0
    private var iconRect: CGRect = .zero      // Cocoa coordinates
    private var orientation = "bottom"
    private var leftAt: Date?
    private var mouseWasDown = false
    private var lastRefresh = Date.distantPast
    /// Last preview of every window, so the next hover shows real thumbnails right away.
    private var cache: [CGWindowID: NSImage] = [:]
    private var showWork: DispatchWorkItem?

    private static let dwell: TimeInterval = 0.12
    private static let leaveGrace: TimeInterval = 0.3

    var isVisible: Bool { panel?.isVisible ?? false }

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    private func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { DockPreview.shared.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        localClick = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                let d = DockPreview.shared
                guard d.isVisible, let p = d.panel, event.window === p else { return false }
                d.mouseWasDown = true // handled here: the polling fallback must not click a second time
                d.click(at: NSEvent.mouseLocation)
                return true
            }
            return handled ? nil : event
        }
        // Clicking anywhere else (the Dock icon included) closes the previews.
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { _ in
            MainActor.assumeIsolated {
                let d = DockPreview.shared
                if d.isVisible, let f = d.panel?.frame, !f.contains(NSEvent.mouseLocation) { d.hide() }
            }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let m = localClick { NSEvent.removeMonitor(m) }
        if let m = globalClick { NSEvent.removeMonitor(m) }
        localClick = nil
        globalClick = nil
        hide()
    }

    // MARK: Polling

    private func tick() {
        let p = NSEvent.mouseLocation
        let down = NSEvent.pressedMouseButtons & 1 != 0
        defer { mouseWasDown = down }

        if isVisible {
            trackWhileVisible(p, down: down)
            return
        }
        guard !down, !AltTabController.shared.active, DockMinimizer.isNearDock(p), isTrusted(prompt: false) else {
            lastPoint = p; stillSince = Date(); return
        }
        if p != lastPoint {
            lastPoint = p
            stillSince = Date()
            return
        }
        guard Date().timeIntervalSince(stillSince) >= Self.dwell, testedPoint != p else { return }
        testedPoint = p
        lookup(at: p)
    }

    private func trackWhileVisible(_ p: CGPoint, down: Bool) {
        guard let frame = panel?.frame else { return }
        if frame.contains(p) {
            leftAt = nil
            // Paneless isn't the active app here, so macOS would keep the cursor of the app behind
            // (e.g. the text cursor): show the normal arrow over the panel.
            NSCursor.arrow.set()
            let target = target(at: p)
            if model.hovered != target { model.hovered = target }
            if down && !mouseWasDown { click(at: p) } // fallback if the click monitor misses it
            refreshThumbnailsIfDue()
            return
        }
        if model.hovered != nil { model.hovered = nil }
        if iconRect.insetBy(dx: -2, dy: -2).contains(p) || corridor(to: frame).contains(p) {
            leftAt = nil
            refreshThumbnailsIfDue()
            return
        }
        // Moved along the Dock to another icon: switch to that app's previews.
        if DockMinimizer.isNearDock(p), !iconRect.contains(p) {
            if testedPoint != p { testedPoint = p; lookup(at: p) }
        }
        if leftAt == nil { leftAt = Date() }
        if let t = leftAt, Date().timeIntervalSince(t) >= Self.leaveGrace { hide() }
    }

    /// The thin band between the icon and the previews, so moving the mouse up doesn't close them.
    private func corridor(to frame: CGRect) -> CGRect {
        switch orientation {
        case "left":  return CGRect(x: iconRect.maxX - 2, y: frame.minY, width: frame.minX - iconRect.maxX + 4, height: frame.height)
        case "right": return CGRect(x: frame.maxX - 2, y: frame.minY, width: iconRect.minX - frame.maxX + 4, height: frame.height)
        default:      return CGRect(x: frame.minX, y: iconRect.maxY - 2, width: frame.width, height: frame.minY - iconRect.maxY + 4)
        }
    }

    // MARK: Looking up the Dock icon

    private func lookup(at p: CGPoint) {
        guard !lookupInFlight else { return }
        lookupInFlight = true
        lookupID += 1
        let id = lookupID
        let ax = Geometry.axPoint(fromCocoa: p)
        Self.axQueue.async {
            let hit = DockPreview.dockIcon(atAX: ax)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let d = DockPreview.shared
                    d.lookupInFlight = false
                    guard d.lookupID == id, let hit else { return }
                    let rect = Geometry.flip(hit.frameAX)
                    guard rect.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation),
                          let app = DockMinimizer.runningApp(forBundleURL: hit.bundleURL) else { return }
                    if d.isVisible && app.processIdentifier == d.pid { d.iconRect = rect; return }
                    d.show(app: app, iconRect: rect)
                }
            }
        }
    }

    nonisolated private static func dockIcon(atAX p: CGPoint) -> DockIconHit? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &element) == .success,
              let el = element else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock" else { return nil }
        var sub: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub) == .success,
              (sub as? String) == "AXApplicationDockItem" else { return nil }
        var urlRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXURLAttribute as CFString, &urlRef) == .success,
              let url = urlRef as? URL else { return nil }
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        var pos = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pv = posRef, let sv = sizeRef,
              AXValueGetValue(pv as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return nil }
        return DockIconHit(bundleURL: url, frameAX: CGRect(origin: pos, size: size))
    }

    // MARK: Showing

    private func show(app: NSRunningApplication, iconRect rect: CGRect) {
        let pid = app.processIdentifier
        let windows = FocusHistory.shared.sorted(WindowEnumerator.allDesktopWindows().filter { $0.pid == pid })
        let name = app.localizedName ?? ""

        // Minimized windows come from accessibility, which can be slow: add them when they arrive.
        let known = Set(windows.map(\.id))
        let id = lookupID
        if pid != getpid() {
            Self.axQueue.async {
                let minimized = WindowEnumerator.minimizedWindows(apps: [(pid, name)], excluding: known)
                guard !minimized.isEmpty else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let d = DockPreview.shared
                        // Still on this app's icon (or its previews)?
                        let still = d.isVisible || d.iconRect.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
                        guard still, d.pid == pid, d.lookupID == id else { return }
                        d.model.items.append(contentsOf: minimized)
                        d.relayout()
                    }
                }
            }
        }
        guard !windows.isEmpty || pid != getpid() else { hide(); return }

        self.pid = pid
        iconRect = rect
        orientation = (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String) ?? "bottom"
        leftAt = nil
        model.appName = name
        model.items = windows
        model.thumbnails = [:]
        model.hovered = nil
        if windows.isEmpty {
            // Maybe only minimized windows: wait for them before showing anything.
            hidePanelOnly()
            return
        }
        // Show at once with cached thumbnails; otherwise capture first (briefly) so the previews
        // don't flash the app icon before the real thumbnails arrive.
        let needed = windows.filter { !$0.isMinimized }.map(\.id)
        model.thumbnails = cache.filter { needed.contains($0.key) }
        showWork?.cancel()
        if needed.allSatisfy({ cache[$0] != nil }) {
            relayout()
            refreshThumbnails()
            return
        }
        hidePanelOnly()
        let session = lookupID
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                let d = DockPreview.shared
                guard d.lookupID == session, d.pid == pid, !d.isVisible,
                      d.iconRect.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else { return }
                d.relayout()
            }
        }
        showWork = work
        refreshThumbnails(completion: { DispatchQueue.main.async(execute: work) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work) // never wait longer than this
    }

    /// Sizes and places the panel for the current windows (also after one is closed or added).
    private func relayout() {
        guard !model.items.isEmpty else { hide(); return }
        let screen = NSScreen.screens.first { $0.frame.intersects(iconRect) } ?? NSScreen.main
        guard let screen else { return }
        let layout = DockPreviewLayout.fitting(count: model.items.count, screenWidth: screen.visibleFrame.width)
        model.layout = layout
        let size = layout.size
        let v = screen.frame
        var origin: CGPoint
        switch orientation {
        case "left":  origin = CGPoint(x: iconRect.maxX + 6, y: iconRect.midY - size.height / 2)
        case "right": origin = CGPoint(x: iconRect.minX - 6 - size.width, y: iconRect.midY - size.height / 2)
        default:      origin = CGPoint(x: iconRect.midX - size.width / 2, y: iconRect.maxY + 6)
        }
        origin.x = min(max(origin.x, v.minX + 6), v.maxX - size.width - 6)
        origin.y = min(max(origin.y, v.minY + 6), v.maxY - size.height - 6)
        let frame = NSRect(origin: origin, size: size).integral

        if panel == nil {
            let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
            p.hidesOnDeactivate = false
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.becomesKeyOnlyIfNeeded = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.contentView = FirstMouseHostingView(rootView: DockPreviewView(model: model))
            panel = p
        }
        guard let p = panel else { return }
        let wasVisible = p.isVisible
        p.setFrame(frame, display: true)
        if !wasVisible {
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                p.animator().alphaValue = 1
            }
        }
        p.invalidateShadow()
    }

    func hide() {
        showWork?.cancel()
        hidePanelOnly()
        model.items = []
        model.hovered = nil
        pid = 0
        leftAt = nil
        testedPoint = NSEvent.mouseLocation // don't reopen until the mouse moves
    }

    private func hidePanelOnly() {
        panel?.orderOut(nil)
    }

    private func refreshThumbnailsIfDue() {
        if Date().timeIntervalSince(lastRefresh) > 0.7 { refreshThumbnails() }
    }

    private func refreshThumbnails(completion: (@MainActor () -> Void)? = nil) {
        lastRefresh = Date()
        let ids = model.items.filter { !$0.isMinimized }.map(\.id)
        let current = pid
        let width = max(model.layout.tileWidth, 200)
        ThumbnailProvider.shared.capture(ids: ids, tileWidth: width, update: { id, image in
            let d = DockPreview.shared
            if d.cache.count > 300 { d.cache.removeAll() } // closed windows pile up otherwise
            d.cache[id] = image
            guard d.pid == current else { return }
            d.model.thumbnails[id] = image
        }, completion: completion)
    }

    // MARK: Clicks

    private func target(at p: CGPoint) -> DockPreviewTarget? {
        guard let frame = panel?.frame else { return nil }
        let local = CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y)
        let L = model.layout
        for i in model.items.indices {
            if L.closeButton(i).insetBy(dx: -2, dy: -2).contains(local) { return .close(i) }
            if !model.items[i].isMinimized, L.minimizeButton(i).insetBy(dx: -2, dy: -2).contains(local) { return .minimize(i) }
            if L.tile(i).insetBy(dx: -4, dy: -4).contains(local) { return .tile(i) }
        }
        return nil
    }

    private func click(at p: CGPoint) {
        guard let target = target(at: p), model.items.indices.contains(target.index) else { return }
        let item = model.items[target.index]
        switch target {
        case .tile:
            hide()
            FocusHistory.shared.touch(item.id)
            WindowFocuser.focus(item)
        case .close:
            WindowActions.close(item)
            model.items.remove(at: target.index)
            model.hovered = nil
            relayout()
        case .minimize:
            WindowActions.minimize(item)
            model.items[target.index].isMinimized = true
            model.thumbnails[item.id] = nil
            model.hovered = nil
        }
    }
}
