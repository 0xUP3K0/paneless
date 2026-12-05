// Paneless – Double-click a title bar to maximize / restore.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

/// Double-clicking a window's title bar toggles maximize ↔ smaller (like on Windows).
/// Uses a mouse event tap so macOS' own title-bar double-click action doesn't run as well.
@MainActor
final class TitleBarDoubleClick {
    static let shared = TitleBarDoubleClick()

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var swallowNextMouseUp = false

    /// Title bar / toolbar band height (covers unified toolbars like Finder, Safari, Mail).
    private let bandHeight: CGFloat = 56
    private let titleBarRoles: Set<String> = ["AXWindow", "AXToolbar", "AXStaticText", "AXGroup", "AXUnknown", "AXImage"]

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    func restart() {
        stop()
        if AppSettings.shared.doubleClickMaximize { start() }
    }

    func healthCheck() {
        if let t = tap, !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
    }

    private func start() {
        guard tap == nil, isTrusted(prompt: false) else { return }
        let mask: CGEventMask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: { _, type, event, _ in
            let swallow = MainActor.assumeIsolated { TitleBarDoubleClick.shared.handle(type: type, event: event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            NSLog("\(appDisplayName): could not create mouse event tap")
            return
        }
        tap = t
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func stop() {
        if let t = tap {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
        }
        if let s = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        runLoopSource = nil
        swallowNextMouseUp = false
    }

    /// Returns true if the event should be swallowed.
    func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return false
        case .leftMouseUp:
            if swallowNextMouseUp {
                swallowNextMouseUp = false
                return true
            }
            return false
        case .leftMouseDown:
            guard AppSettings.shared.doubleClickMaximize,
                  event.getIntegerValueField(.mouseEventClickState) == 2,
                  event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
            else { return false }
            let p = event.location // global, top-left origin (= AX coordinates)

            // Our own windows behave normally (and AX calls into ourselves would block).
            let cocoa = Geometry.axPoint(fromCocoa: p) // flip is symmetric
            if NSApp.window(withWindowNumber: NSWindow.windowNumber(at: cocoa, belowWindowWithWindowNumber: 0)) != nil {
                return false
            }
            guard let window = titleBarWindow(at: p) else { return false }
            swallowNextMouseUp = true
            DispatchQueue.main.async {
                MainActor.assumeIsolated { WindowManager.shared.toggleMaximize(window) }
            }
            return true
        default:
            return false
        }
    }

    /// The standard window whose title bar/toolbar background is at `p`, if any.
    private func titleBarWindow(at p: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &element) == .success,
              let el = element else { return nil }

        var roleValue: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleValue)
        guard let role = roleValue as? String, titleBarRoles.contains(role) else { return nil }

        var window: AXUIElement = el
        if role != kAXWindowRole {
            var w: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &w) == .success, let w else { return nil }
            window = (w as! AXUIElement)
        }

        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole)
        guard (subrole as? String) == kAXStandardWindowSubrole else { return nil }

        guard let frame = WindowManager.shared.frame(of: window),
              p.y >= frame.minY, p.y - frame.minY <= bandHeight else { return nil }
        return window
    }
}
