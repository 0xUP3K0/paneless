// Paneless – Aero Shake: shake a window while dragging it to minimize all other windows on this
// desktop; shake it again to bring them back (like Windows).
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

@MainActor
final class AeroShake {
    static let shared = AeroShake()

    private var monitors: [Any] = []
    private var ownTimer: Timer?

    // The drag in progress
    private var startPoint: CGPoint = .zero
    private var extreme: CGFloat = 0
    private var direction: CGFloat = 0     // +1 right, -1 left, 0 not yet known
    private var reversals: [Date] = []
    private var firedThisDrag = false

    // The last shake, to undo it with the next one
    private var keptWindow: CGWindowID?
    private var keptAX: AXUIElement?       // the shaken window (another app's)
    private var keptPid: pid_t = 0
    private var minimizedByUs: [(info: WindowInfo, ax: AXUIElement?)] = []

    private static let minSwing: CGFloat = 14        // pt the mouse must travel before turning
    private static let neededReversals = 3
    private static let window: TimeInterval = 1.0    // s within which the turns must happen
    private static let titleBarHeight: CGFloat = 56  // drags that start lower are not window moves

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    private func start() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { _ in
            MainActor.assumeIsolated { AeroShake.shared.mouseDown() }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { _ in
            MainActor.assumeIsolated { AeroShake.shared.mouseDragged() }
        }) { monitors.append(m) }
        // Our own windows: global monitors don't see their events, so follow their moves instead.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged], handler: { event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseDown { AeroShake.shared.mouseDown() } else { AeroShake.shared.mouseDragged() }
            }
            return event
        }) { monitors.append(m) }
    }

    private func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    // MARK: Detecting the shake (mouse movement only – nothing expensive per event)

    private func mouseDown() {
        startPoint = NSEvent.mouseLocation
        extreme = startPoint.x
        direction = 0
        reversals = []
        firedThisDrag = false
    }

    private func mouseDragged() {
        guard !firedThisDrag else { return }
        let x = NSEvent.mouseLocation.x
        if direction == 0 {
            if abs(x - extreme) >= Self.minSwing { direction = x > extreme ? 1 : -1; extreme = x }
            return
        }
        if (x - extreme) * direction > 0 {
            extreme = x // still going the same way
        } else if abs(x - extreme) >= Self.minSwing {
            // Turned around far enough: one reversal.
            direction = -direction
            extreme = x
            let now = Date()
            reversals.append(now)
            reversals.removeAll { now.timeIntervalSince($0) > Self.window }
            if reversals.count >= Self.neededReversals {
                firedThisDrag = true
                shakeDetected()
            }
        }
    }

    // MARK: Acting on it

    private func shakeDetected() {
        guard isTrusted(prompt: false) else { return }
        let p = NSEvent.mouseLocation

        // Which window is being dragged? The one under the cursor – and the drag must have started
        // in its title bar (the cursor keeps the same offset from the window while it moves).
        var keptID: CGWindowID?
        var ax: AXUIElement?
        var pid: pid_t = getpid()
        let number = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
        if let own = NSApp.window(withWindowNumber: number) {
            guard p.y >= own.frame.maxY - Self.titleBarHeight else { return }
            keptID = CGWindowID(own.windowNumber)
        } else {
            guard let w = WindowManager.shared.windowUnder(cocoaPoint: p),
                  let f = WindowManager.shared.frame(of: w) else { return }
            let axP = Geometry.axPoint(fromCocoa: p)
            guard axP.y - f.minY <= Self.titleBarHeight else { return }
            keptID = WindowEnumerator.windowID(of: w)
            ax = w
            AXUIElementGetPid(w, &pid)
        }
        guard let kept = keptID else { return }

        if kept == keptWindow, !minimizedByUs.isEmpty {
            restore()
        } else {
            keptAX = ax
            keptPid = pid
            minimizeOthers(keeping: kept)
        }
    }

    private func minimizeOthers(keeping kept: CGWindowID) {
        let others = WindowEnumerator.onScreenWindows().filter { $0.id != kept && !$0.isMinimized }
        guard !others.isEmpty else { return }
        var done: [(info: WindowInfo, ax: AXUIElement?)] = []
        for info in others {
            if info.pid == getpid() {
                guard let w = NSApp.windows.first(where: { $0.windowNumber == Int(info.id) }),
                      w.styleMask.contains(.miniaturizable) else { continue }
                w.miniaturize(nil)
                done.append((info, nil))
            } else if let w = WindowFocuser.axWindow(for: info),
                      AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
                done.append((info, w))
            }
        }
        keptWindow = kept
        minimizedByUs = done
    }

    private func restore() {
        for entry in minimizedByUs.reversed() {
            if let w = entry.ax {
                AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            } else {
                NSApp.windows.first { $0.windowNumber == Int(entry.info.id) }?.deminiaturize(nil)
            }
        }
        minimizedByUs = []
        // The restored windows come up on top; put the shaken window back in front, with focus.
        // Twice: once the restore animation is done, and again for apps that raise their windows late.
        let id = keptWindow, ax = keptAX, pid = keptPid
        for delay in [0.35, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { AeroShake.focusKept(id: id, ax: ax, pid: pid) }
            }
        }
        keptWindow = nil
        keptAX = nil
    }

    private static func focusKept(id: CGWindowID?, ax: AXUIElement?, pid: pid_t) {
        if let ax {
            AXUIElementSetAttributeValue(ax, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(ax, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        } else if let id, let w = NSApp.windows.first(where: { $0.windowNumber == Int(id) }) {
            WindowFocuser.focusOwn(w)
        }
    }
}
