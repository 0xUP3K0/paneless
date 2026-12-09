// Paneless – click the Dock icon of the app you're using to minimize it, click again to bring its
// windows back (like the Windows taskbar).
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

/// The app behind a Dock icon (looked up in the background).
private struct DockHit: Sendable {
    let bundleURL: URL
}

@MainActor
final class DockMinimizer {
    static let shared = DockMinimizer()

    private var downMonitor: Any?
    private var upMonitor: Any?
    private static let axQueue = DispatchQueue(label: "paneless.dock", qos: .userInteractive)

    // The click in progress
    private var clickID = 0
    private var downPoint: CGPoint = .zero
    private var frontPidAtDown: pid_t?
    private var hit: DockHit?
    private var mouseUpSeen = false
    /// Apps whose windows we minimized and that were still minimized when the button went down.
    private var restoreAtDown: Set<pid_t> = []
    /// Whether the active app had a visible window when the button went down.
    private var frontHadWindowsAtDown = false
    /// Paneless itself was active with a visible window when the Dock was clicked.
    private var ownClickAt: Date?

    /// Windows we minimized per app, to bring exactly those back on the next click.
    private var minimizedByUs: [pid_t: [AXUIElement]] = [:]

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    private func start() {
        guard downMonitor == nil else { return }
        downMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in
            MainActor.assumeIsolated { DockMinimizer.shared.mouseDown() }
        }
        upMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
            MainActor.assumeIsolated { DockMinimizer.shared.mouseUp() }
        }
    }

    private func stop() {
        if let m = downMonitor { NSEvent.removeMonitor(m) }
        if let m = upMonitor { NSEvent.removeMonitor(m) }
        downMonitor = nil
        upMonitor = nil
    }

    /// True once, right after a Dock click while Paneless was in use with a visible window.
    func consumeOwnDockClick() -> Bool {
        defer { ownClickAt = nil }
        guard AppSettings.shared.dockClickMinimizes, let t = ownClickAt else { return false }
        return Date().timeIntervalSince(t) < 1.5
    }

    // MARK: Clicks

    private func mouseDown() {
        clickID += 1
        hit = nil
        mouseUpSeen = false
        let p = NSEvent.mouseLocation
        downPoint = p
        guard isTrusted(prompt: false), Self.isNearDock(p) else { return }
        // The state before the Dock reacts to the click (it may restore a window on its own).
        frontPidAtDown = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if frontPidAtDown == getpid() {
            // Our own app: no accessibility calls into ourselves (they would block); the Dock's
            // "reopen" request that follows the click does the minimizing (see AppDelegate).
            frontHadWindowsAtDown = false
            let visible = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.styleMask.contains(.titled) }
            ownClickAt = visible ? Date() : nil
        } else {
            ownClickAt = nil
            frontHadWindowsAtDown = frontPidAtDown.map { pid in
                Self.standardWindows(pid: pid).contains { !Self.isMinimized($0) }
            } ?? false
        }
        restoreAtDown = []
        for (pid, windows) in minimizedByUs {
            if windows.contains(where: { Self.isMinimized($0) }) {
                restoreAtDown.insert(pid)
            } else {
                minimizedByUs[pid] = nil // brought back some other way
            }
        }
        let ax = Geometry.axPoint(fromCocoa: p)
        let id = clickID
        Self.axQueue.async {
            let found = DockMinimizer.dockItem(atAX: ax)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let d = DockMinimizer.shared
                    guard d.clickID == id else { return }
                    d.hit = found
                    if d.mouseUpSeen { d.evaluate() }
                }
            }
        }
    }

    private func mouseUp() {
        let p = NSEvent.mouseLocation
        // A drag (rearranging Dock icons) is not a click.
        guard hypot(p.x - downPoint.x, p.y - downPoint.y) < 6 else { hit = nil; return }
        mouseUpSeen = true
        if hit != nil { evaluate() }
    }

    private func evaluate() {
        guard let hit else { return }
        self.hit = nil
        guard let app = Self.runningApp(forBundleURL: hit.bundleURL) else {
            DiagLog.line("dock: no running app for \(hit.bundleURL.path)")
            return
        }
        guard app.processIdentifier != getpid() else { return }
        let pid = app.processIdentifier
        let wasFront = frontPidAtDown == pid && frontHadWindowsAtDown
        let restore = restoreAtDown.contains(pid)
        DiagLog.line("dock: \(app.bundleIdentifier ?? "?") front=\(frontPidAtDown == pid) hadWindows=\(frontHadWindowsAtDown) restore=\(restore)")
        // Let the Dock finish its own handling of the click first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            MainActor.assumeIsolated { DockMinimizer.shared.toggle(pid: pid, wasFront: wasFront, restore: restore) }
        }
    }

    private func toggle(pid: pid_t, wasFront: Bool, restore: Bool) {
        if !restore {
            let visible = Self.standardWindows(pid: pid).filter { !Self.isMinimized($0) }
            guard wasFront, !visible.isEmpty else { return }
            // Active app clicked again: minimize its windows.
            for w in visible { Self.minimize(w) }
            DiagLog.line("dock: minimized \(visible.count) window(s), now minimized: \(visible.filter { Self.isMinimized($0) }.count)")
            minimizedByUs[pid] = visible
            return
        }
        // Clicked again after minimizing: bring back every window we minimized (the Dock restores only one).
        guard let ours = minimizedByUs.removeValue(forKey: pid) else { return }
        let stillMinimized = ours.filter { Self.isMinimized($0) }
        for w in stillMinimized.reversed() {
            AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        if let first = ours.first {
            AXUIElementPerformAction(first, kAXRaiseAction as CFString)
        }
    }

    // MARK: Helpers

    /// Cheap pre-check: is the point in the strip where the Dock lives?
    static func isNearDock(_ p: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) else { return false }
        let f = screen.frame
        let orientation = (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String) ?? "bottom"
        let strip: CGFloat = 160
        switch orientation {
        case "left": return p.x <= f.minX + strip
        case "right": return p.x >= f.maxX - strip
        default: return p.y <= f.minY + strip
        }
    }

    nonisolated private static func dockItem(atAX p: CGPoint) -> DockHit? {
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
        return DockHit(bundleURL: url)
    }

    /// The running app behind a Dock icon's bundle URL (by path, or by app ID if the paths differ slightly).
    static func runningApp(forBundleURL url: URL) -> NSRunningApplication? {
        let path = normalized(url)
        let bundleID = Bundle(url: url)?.bundleIdentifier
        return NSWorkspace.shared.runningApplications.first { app in
            (app.bundleURL.map(normalized) == path) || (bundleID != nil && app.bundleIdentifier == bundleID)
        }
    }

    private static func normalized(_ url: URL) -> String {
        var p = url.standardizedFileURL.resolvingSymlinksInPath().path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p.lowercased()
    }

    /// Real document windows: standard windows, or any window with a minimize button
    /// (apps with their own title bar, e.g. Electron apps like Discord, don't always say "standard").
    private static func standardWindows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
              let list = ref as? [AXUIElement] else { return [] }
        return list.filter { w in
            var sub: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
            if (sub as? String) == (kAXStandardWindowSubrole as String) { return true }
            return minimizeButton(w) != nil
        }
    }

    private static func minimizeButton(_ w: AXUIElement) -> AXUIElement? {
        var b: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXMinimizeButtonAttribute as CFString, &b) == .success,
              let r = b, CFGetTypeID(r) == AXUIElementGetTypeID() else { return nil }
        return (r as! AXUIElement)
    }

    /// Asks for "minimized"; if the app ignores that, presses the window's yellow button.
    private static func minimize(_ w: AXUIElement) {
        let ok = AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
        if !ok || !isMinimized(w), let button = minimizeButton(w) {
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
    }

    private static func isMinimized(_ w: AXUIElement) -> Bool {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &v) == .success && (v as? Bool) == true
    }
}
