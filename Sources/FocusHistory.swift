// Paneless – remembers which windows were used most recently, so Alt-Tab lists them like Windows does
// (last used first), no matter which desktop (Space) they're on.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

@MainActor
final class FocusHistory {
    static let shared = FocusHistory()

    /// Most recently focused first.
    private var order: [CGWindowID] = []
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var lookupInFlight = false
    private static let queue = DispatchQueue(label: "paneless.focushistory", qos: .utility)
    private static let limit = 300

    func start() {
        guard timer == nil else { return }
        // Seed with the current front-to-back order of this desktop.
        for w in WindowEnumerator.onScreenWindows().reversed() { touch(w.id) }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { FocusHistory.shared.recordFocusedWindow() }
        }
        let t = Timer(timeInterval: 0.4, repeats: true) { _ in
            MainActor.assumeIsolated { FocusHistory.shared.recordFocusedWindow() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let o = observer { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        observer = nil
    }

    /// Moves a window to the front of the history.
    func touch(_ id: CGWindowID) {
        if order.first == id { return }
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
        if order.count > Self.limit { order.removeLast(order.count - Self.limit) }
    }

    /// Sorts windows by last use; windows never seen keep their relative order after the known ones.
    func sorted(_ windows: [WindowInfo]) -> [WindowInfo] {
        var rank: [CGWindowID: Int] = [:]
        for (i, id) in order.enumerated() { rank[id] = i }
        return windows.enumerated().sorted { a, b in
            switch (rank[a.element.id], rank[b.element.id]) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
    }

    /// Notes the window that currently has keyboard focus.
    func recordFocusedWindow() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        if app.processIdentifier == getpid() {
            if let w = NSApp.keyWindow, w.styleMask.contains(.titled) { touch(CGWindowID(w.windowNumber)) }
            return
        }
        guard !lookupInFlight, isTrusted(prompt: false) else { return }
        lookupInFlight = true
        let pid = app.processIdentifier
        // Accessibility can stall if an app hangs, so ask off the main thread.
        Self.queue.async {
            let id = FocusHistory.focusedWindowID(pid: pid)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let h = FocusHistory.shared
                    h.lookupInFlight = false
                    if let id { h.touch(id) }
                }
            }
        }
    }

    nonisolated private static func focusedWindowID(pid: pid_t) -> CGWindowID? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &ref) == .success,
              let r = ref, CFGetTypeID(r) == AXUIElementGetTypeID() else { return nil }
        return WindowEnumerator.windowID(of: r as! AXUIElement)
    }
}
