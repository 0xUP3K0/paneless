// Paneless – menu on the green (zoom) button: hover it in any window to move, resize or arrange it
// (like macOS' own menu, plus Snap Layouts as on Windows 11's maximize button).
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import SwiftUI

/// What the cursor rests on: the zoom button of another app's window, or of one of our own windows.
private enum ZoomTarget {
    case ax(AXUIElement)
    case own(NSWindow)
}

/// Result of the background accessibility lookup.
private struct ZoomHit: @unchecked Sendable {
    let window: AXUIElement
    let buttonAX: CGRect   // top-left based
}

@MainActor
final class ZoomButtonFlyout {
    static let shared = ZoomButtonFlyout()

    private let model = ZoomMenuModel()
    private var panel: NSPanel?
    private var timer: Timer?
    private var localClick: Any?
    private var globalClick: Any?

    // Hover detection
    private var lastPoint = CGPoint(x: -1, y: -1)
    private var stillSince = Date()
    private var testedPoint: CGPoint?
    private var lookupInFlight = false

    // While visible
    private var target: ZoomTarget?
    private var buttonRect: CGRect = .zero       // Cocoa coordinates
    private var screen: NSScreen?
    private var leftAt: Date?
    private var mouseWasDown = false

    private static let dwell: TimeInterval = 0.18
    private static let leaveGrace: TimeInterval = 0.3
    private static let axQueue = DispatchQueue(label: "paneless.zoombutton", qos: .userInteractive)

    var isVisible: Bool { panel?.isVisible ?? false }

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    private func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { ZoomButtonFlyout.shared.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        localClick = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                let f = ZoomButtonFlyout.shared
                guard f.isVisible, let p = f.panel, event.window === p else { return false }
                f.click(at: NSEvent.mouseLocation)
                return true
            }
            return handled ? nil : event
        }
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { _ in
            MainActor.assumeIsolated {
                let f = ZoomButtonFlyout.shared
                if f.isVisible, let frame = f.panel?.frame, !frame.contains(NSEvent.mouseLocation) { f.hide() }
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
        if down || AltTabController.shared.active || !isTrusted(prompt: false) {
            stillSince = Date(); lastPoint = p; return
        }
        if p != lastPoint {
            lastPoint = p
            stillSince = Date()
            return
        }
        guard Date().timeIntervalSince(stillSince) >= Self.dwell, testedPoint != p, !lookupInFlight else { return }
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
            let item = item(at: p)
            if model.hovered != item { model.hovered = item }
            // Fallback for clicks that don't reach the local monitor.
            if down && !mouseWasDown { click(at: p) }
            return
        }
        if model.hovered != nil { model.hovered = nil }
        // The button itself and the gap between button and flyout keep it open.
        let corridor = buttonRect.union(CGRect(x: buttonRect.minX, y: frame.maxY - 2,
                                               width: buttonRect.width, height: buttonRect.minY - frame.maxY + 4))
        if buttonRect.insetBy(dx: -4, dy: -4).contains(p) || corridor.insetBy(dx: -6, dy: 0).contains(p) {
            leftAt = nil
            return
        }
        if leftAt == nil { leftAt = Date() }
        if let t = leftAt, Date().timeIntervalSince(t) >= Self.leaveGrace { hide() }
    }

    // MARK: Finding the zoom button under the cursor

    private func lookup(at p: CGPoint) {
        // Our own windows: no accessibility round-trip into our own process.
        for w in NSApp.windows where w.isVisible && w.frame.contains(p) {
            guard let b = w.standardWindowButton(.zoomButton), !b.isHidden, b.isEnabled else { return }
            let r = w.convertToScreen(b.convert(b.bounds, to: nil))
            if r.contains(p) { show(for: .own(w), buttonRect: r) }
            return
        }
        // Cheap pre-filter: only ask accessibility when the cursor is in the title-bar corner of a window.
        let ax = Geometry.axPoint(fromCocoa: p)
        guard Self.nearTrafficLights(ax) else { return }

        lookupInFlight = true
        Self.axQueue.async {
            let hit = Self.zoomButton(atAX: ax)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let f = ZoomButtonFlyout.shared
                    f.lookupInFlight = false
                    guard let hit, !f.isVisible else { return }
                    let rect = Geometry.flip(hit.buttonAX)
                    // Only if the cursor is still there.
                    guard rect.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else { return }
                    f.show(for: .ax(hit.window), buttonRect: rect)
                }
            }
        }
    }

    /// True when the point lies in the top-left corner of the topmost normal window under it.
    private static func nearTrafficLights(_ ax: CGPoint) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        for w in list {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard r.contains(ax) else { continue }
            // The first (frontmost) window containing the point decides.
            guard (w[kCGWindowLayer as String] as? Int) == 0 else { return false }
            return ax.x - r.minX <= 130 && ax.y - r.minY <= 60
        }
        return false
    }

    nonisolated private static func zoomButton(atAX p: CGPoint) -> ZoomHit? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &element) == .success,
              let el = element else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        guard pid != getpid() else { return nil }

        var sub: CFTypeRef?
        // The green button is a "full screen button" in most windows and a "zoom button" in the rest.
        guard AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub) == .success,
              let subrole = sub as? String,
              subrole == (kAXFullScreenButtonSubrole as String) || subrole == (kAXZoomButtonSubrole as String)
        else { return nil }
        var enabled: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXEnabledAttribute as CFString, &enabled) == .success,
           (enabled as? Bool) == false { return nil }

        var win: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &win) != .success || win == nil {
            AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &win)
        }
        guard let w = win, CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        let window = w as! AXUIElement

        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        var pos = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pv = posRef, let sv = sizeRef,
              AXValueGetValue(pv as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return nil }
        return ZoomHit(window: window, buttonAX: CGRect(origin: pos, size: size))
    }

    // MARK: Showing

    private func show(for t: ZoomTarget, buttonRect r: CGRect) {
        let s = NSScreen.screens.first { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) } ?? NSScreen.main
        guard let s else { return }
        let width = ZoomMenuGeometry.width
        let v = s.visibleFrame

        // Below the button like macOS' menu – above it if there's no room.
        let below = ZoomMenuGeometry(arrowOnTop: true, showNextDisplay: NSScreen.screens.count > 1)
        let roomBelow = r.minY - 3 - below.height >= v.minY + 4
        let g = roomBelow ? below : ZoomMenuGeometry(arrowOnTop: false, showNextDisplay: NSScreen.screens.count > 1)
        var x = r.midX - 34
        x = min(max(x, v.minX + 6), v.maxX - width - 6)
        let y = roomBelow ? r.minY - 3 - g.height : r.maxY + 3
        let frame = NSRect(x: x, y: y, width: width, height: g.height).integral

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
            p.contentView = FirstMouseHostingView(rootView: ZoomMenuView(model: model))
            panel = p
        }
        target = t
        buttonRect = r
        screen = s
        leftAt = nil
        model.hovered = nil
        model.geometry = g
        model.arrowX = r.midX - frame.minX

        guard let p = panel else { return }
        p.setFrame(frame, display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        p.invalidateShadow()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            p.animator().alphaValue = 1
        }
    }

    func hide() {
        guard let p = panel, p.isVisible else { return }
        p.orderOut(nil)
        model.hovered = nil
        target = nil
        leftAt = nil
        testedPoint = NSEvent.mouseLocation // don't reopen until the mouse moves
    }

    // MARK: Picking an item

    private func item(at p: CGPoint) -> FlyoutItem? {
        guard let frame = panel?.frame else { return nil }
        return model.geometry.item(at: CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y))
    }

    private func click(at p: CGPoint) {
        guard let item = item(at: p), let t = target, let s = screen ?? NSScreen.main else { return }
        hide()
        switch item {
        case .move(let a):
            place(t, a, on: s, assist: true)
        case .zone(let l, let z):
            let zones = SnapLayout.all[l].zones
            place(t, zones[z], on: s, assist: false)
            SnapAssist.shared.offer(zones: zones.filter { $0 != zones[z] }, placedWindow: windowID(t), screen: s)
        case .arrange(let i):
            arrange(t, zones: ZoomMenu.arrangements[i].zones, on: s)
        case .fullScreen:
            switch t {
            case .own(let w): w.toggleFullScreen(nil)
            case .ax(let w): AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue)
            }
        case .nextDisplay:
            switch t {
            case .own(let w):
                let screens = NSScreen.screens
                if let i = screens.firstIndex(where: { $0 == s }), screens.count > 1 {
                    let next = screens[(i + 1) % screens.count]
                    WindowManager.shared.snapOwnWindow(w, action: .center, screen: next, before: Geometry.flip(w.frame))
                }
            case .ax(let w):
                WindowManager.shared.perform(.nextDisplay, on: w, offerAssist: false)
            }
        }
    }

    private func windowID(_ t: ZoomTarget) -> CGWindowID? {
        switch t {
        case .own(let w): return CGWindowID(w.windowNumber)
        case .ax(let w): return WindowEnumerator.windowID(of: w)
        }
    }

    /// Moves/resizes the hovered window; `assist` offers Snap Assist for the rest of the screen.
    private func place(_ t: ZoomTarget, _ a: SnapAction, on s: NSScreen, assist: Bool) {
        switch t {
        case .own(let w):
            WindowManager.shared.snapOwnWindow(w, action: a, screen: s, before: Geometry.flip(w.frame))
            if assist, let rest = SnapAssist.complement(of: a) {
                SnapAssist.shared.offer(zones: [rest], placedWindow: CGWindowID(w.windowNumber), screen: s)
            }
        case .ax(let w):
            WindowManager.shared.perform(a, on: w, preFrame: nil, screen: s, offerAssist: assist, flash: false)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        }
    }

    /// Fill & Arrange: the hovered window takes the first zone, the most recently used windows the others.
    private func arrange(_ t: ZoomTarget, zones: [SnapAction], on s: NSScreen) {
        guard let first = zones.first else { return }
        place(t, first, on: s, assist: false)
        let me = windowID(t)
        let others = FocusHistory.shared.sorted(WindowEnumerator.onScreenWindows())
            .filter { $0.id != me && !$0.isMinimized && !$0.isElsewhere }
        var placed: [WindowInfo] = []
        for (zone, info) in zip(zones.dropFirst(), others) {
            if info.pid == getpid() {
                guard let w = NSApp.windows.first(where: { $0.windowNumber == Int(info.id) }) else { continue }
                WindowManager.shared.snapOwnWindow(w, action: zone, screen: s, before: Geometry.flip(w.frame))
            } else {
                guard let w = WindowFocuser.axWindow(for: info) else { continue }
                WindowManager.shared.perform(zone, on: w, preFrame: nil, screen: s, offerAssist: false, flash: false)
            }
            placed.append(info)
        }
        // Bring them all up, the hovered window last so it ends up in front with focus.
        for info in placed.reversed() { WindowFocuser.focus(info) }
        switch t {
        case .own(let w): WindowFocuser.focusOwn(w)
        case .ax(let w):
            var pid: pid_t = 0
            AXUIElementGetPid(w, &pid)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        // Not enough windows for every zone: let the user pick for the rest.
        let filled = 1 + placed.count
        if filled < zones.count {
            SnapAssist.shared.offer(zones: Array(zones.dropFirst(filled)), placedWindow: me, screen: s)
        }
    }
}
