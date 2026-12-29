// Paneless – keeps macOS' own keyboard shortcuts from firing on the same keys as a Paneless shortcut
// (e.g. a macOS screenshot shortcut set to ⌘⇧S in System Settings while Paneless' screenshot uses it).
// The macOS shortcut is only switched off while Paneless runs – nothing in System Settings changes,
// and it's switched back on when Paneless quits or the Paneless feature is turned off.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import Carbon.HIToolbox

@MainActor
final class SystemShortcutGuard {
    static let shared = SystemShortcutGuard()

    private typealias GetValue = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias IsEnabled = @convention(c) (Int32) -> Bool
    private typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32

    /// WindowServer calls for the system-wide ("symbolic") shortcuts, looked up at runtime;
    /// if they're ever missing, the guard simply does nothing.
    private static let api: (get: GetValue, isOn: IsEnabled, set: SetEnabled)? = {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        func find(_ names: [String]) -> UnsafeMutableRawPointer? {
            for n in names {
                if let h = handle, let s = dlsym(h, n) { return s }
                if let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) { return s }
            }
            return nil
        }
        guard let g = find(["SLSGetSymbolicHotKeyValue", "CGSGetSymbolicHotKeyValue"]),
              let i = find(["SLSIsSymbolicHotKeyEnabled", "CGSIsSymbolicHotKeyEnabled"]),
              let s = find(["SLSSetSymbolicHotKeyEnabled", "CGSSetSymbolicHotKeyEnabled"]) else { return nil }
        return (unsafeBitCast(g, to: GetValue.self), unsafeBitCast(i, to: IsEnabled.self), unsafeBitCast(s, to: SetEnabled.self))
    }()

    /// macOS shortcuts we switched off, to switch back on later. Also kept on disk: if Paneless is
    /// stopped without quitting normally (crash, `pkill`), the next start still knows to switch them back on.
    private var disabled: Set<Int32> {
        get { Set((UserDefaults.standard.array(forKey: Self.storeKey) as? [Int] ?? []).map(Int32.init)) }
        set { UserDefaults.standard.set(newValue.map(Int.init).sorted(), forKey: Self.storeKey) }
    }
    private static let storeKey = "pausedSystemShortcuts"

    /// macOS' screenshot shortcuts: save/copy screen, save/copy area, screenshot toolbar.
    private static let screenshotIDs: [Int32] = [28, 29, 30, 31, 184]

    /// Makes sure no macOS shortcut fires on `shortcut` (nil = give everything back).
    func reserve(_ shortcut: Shortcut?) {
        restore()
        guard let shortcut, let api = Self.api else { return }
        let wanted = Self.eventFlags(fromCarbon: shortcut.modifiers)
        // The symbolic shortcut IDs macOS uses are small numbers (screenshots are 28–31 and 184).
        for id in Int32(0)..<Int32(512) where api.isOn(id) {
            var char: UInt16 = 0, key: UInt16 = 0
            var mods: UInt32 = 0
            guard api.get(id, &char, &key, &mods) == 0,
                  UInt32(key) == shortcut.keyCode,
                  mods & Self.modifierMask == wanted else { continue }
            if api.set(id, false) == 0 {
                disabled = disabled.union([id])
                DiagLog.line("shortcuts: macOS shortcut \(id) uses \(shortcut.displayString) – off while Paneless runs")
            }
        }
    }

    /// Switches every macOS shortcut we turned off back on – also ones an earlier run of Paneless
    /// paused before older builds remembered them: a screenshot shortcut that's on in System Settings
    /// but paused right now gets switched back on.
    func restore() {
        guard let api = Self.api else { disabled = []; return }
        var ids = disabled
        let prefs = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString,
                                              "com.apple.symbolichotkeys" as CFString) as? [String: Any] ?? [:]
        for id in Self.screenshotIDs {
            // Not listed in the preferences = macOS' default, which is on.
            let entry = prefs[String(id)] as? [String: Any]
            let enabledInSettings = (entry?["enabled"] as? Bool) ?? (entry?["enabled"] as? Int).map { $0 != 0 } ?? true
            if enabledInSettings, !api.isOn(id) { ids.insert(id) }
        }
        for id in ids where !api.isOn(id) {
            if api.set(id, true) == 0 { DiagLog.line("shortcuts: macOS shortcut \(id) back on") }
        }
        disabled = []
    }

    // ⌘ ⇧ ⌥ ⌃ as WindowServer stores them.
    private static let modifierMask: UInt32 = 0x1E0000

    private static func eventFlags(fromCarbon m: UInt32) -> UInt32 {
        var f: UInt32 = 0
        if m & UInt32(cmdKey) != 0 { f |= 0x100000 }
        if m & UInt32(shiftKey) != 0 { f |= 0x020000 }
        if m & UInt32(optionKey) != 0 { f |= 0x080000 }
        if m & UInt32(controlKey) != 0 { f |= 0x040000 }
        return f
    }
}
