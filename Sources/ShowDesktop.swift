// Paneless – Show Desktop: minimize everything, press again to restore in the original order.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

// MARK: - Show Desktop (like Win + D): minimize everything, press again to restore in the same order

@MainActor
final class DesktopToggler {
    static let shared = DesktopToggler()

    private struct Entry {
        let info: WindowInfo
        let ax: AXUIElement?   // nil = one of our own windows
    }
    /// Front-to-back order at the moment of minimizing.
    private var entries: [Entry] = []
    private var frontPid: pid_t?

    func toggle() {
        SnapAssist.shared.dismiss()
        // Anything visible that can be minimized? Then minimize it (like Win + D).
        // Only when the desktop is already clear, bring the previous windows back.
        let visible = minimizableWindows()
        if !visible.isEmpty {
            minimize(visible)
        } else if entries.contains(where: isStillMinimized) {
            restore()
        } else {
            NSSound.beep()
        }
    }

    private func isStillMinimized(_ e: Entry) -> Bool {
        if let ax = e.ax {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(ax, kAXMinimizedAttribute as CFString, &v) == .success
                && (v as? Bool) == true
        }
        return NSApp.windows.first { $0.windowNumber == Int(e.info.id) }?.isMiniaturized ?? false
    }

    /// Visible, minimizable windows on the current Space, front-to-back.
    private func minimizableWindows() -> [Entry] {
        var list: [Entry] = []
        for info in WindowEnumerator.onScreenWindows() {
            if info.pid == getpid() {
                if let w = NSApp.windows.first(where: { $0.windowNumber == Int(info.id) }),
                   w.isVisible, !w.isMiniaturized, w.styleMask.contains(.miniaturizable) {
                    list.append(Entry(info: info, ax: nil))
                }
                continue
            }
            guard let ax = WindowFocuser.axWindow(for: info) else { continue }
            var fs: CFTypeRef?
            if AXUIElementCopyAttributeValue(ax, "AXFullScreen" as CFString, &fs) == .success, (fs as? Bool) == true { continue }
            var settable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(ax, kAXMinimizedAttribute as CFString, &settable) == .success,
                  settable.boolValue else { continue }
            list.append(Entry(info: info, ax: ax))
        }
        return list
    }

    private func minimize(_ visible: [Entry]) {
        frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var done: [Entry] = []
        for e in visible {
            if let ax = e.ax {
                if AXUIElementSetAttributeValue(ax, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
                    done.append(e)
                }
            } else if let w = NSApp.windows.first(where: { $0.windowNumber == Int(e.info.id) }) {
                w.miniaturize(nil)
                done.append(e)
            }
        }
        // Newly minimized windows go in front; windows from an earlier Show Desktop
        // that are still minimized stay behind them, so one restore brings everything back in order.
        let newIDs = Set(done.map(\.info.id))
        let older = entries.filter { !newIDs.contains($0.info.id) && isStillMinimized($0) }
        entries = done + older
    }

    private func restore() {
        let list = entries
        entries = []
        // Bring back from back to front, so the original top window ends up on top again.
        for e in list.reversed() {
            if let ax = e.ax {
                guard isStillMinimized(e) else { continue }
                AXUIElementSetAttributeValue(ax, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                AXUIElementPerformAction(ax, kAXRaiseAction as CFString)
            } else if let w = NSApp.windows.first(where: { $0.windowNumber == Int(e.info.id) }), w.isMiniaturized {
                w.deminiaturize(nil)
            }
        }
        // Give keyboard focus back to the app that was in front, without reshuffling the order.
        if let first = list.first(where: { $0.info.pid == frontPid }) ?? list.first {
            let pid = first.info.pid
            let ax = first.ax
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated {
                    if pid == getpid() {
                        NSApp.activate()
                    } else {
                        if let ax { AXUIElementSetAttributeValue(ax, kAXMainAttribute as CFString, kCFBooleanTrue) }
                        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
                    }
                }
            }
        }
    }
}
