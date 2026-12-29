// Paneless – Snap actions, default shortcuts and key names.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import Carbon.HIToolbox

// MARK: - Snap actions

enum SnapAction: Int, CaseIterable, Identifiable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, center, restore
    case nextDisplay, previousDisplay
    case showDesktop
    case screenshot

    var id: Int { rawValue }
    var storageKey: String { String(describing: self) }

    var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .leftTwoThirds: return "Left Two Thirds"
        case .rightTwoThirds: return "Right Two Thirds"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .restore: return "Restore"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        case .showDesktop: return "Show Desktop (minimize all)"
        case .screenshot: return "Screenshot (select an area)"
        }
    }

    /// Default shortcuts (⌃⌥ + arrows / letters).
    var defaultShortcut: Shortcut {
        let co = controlKey | optionKey
        switch self {
        case .leftHalf: return Shortcut(kVK_LeftArrow, co)
        case .rightHalf: return Shortcut(kVK_RightArrow, co)
        case .topHalf: return Shortcut(kVK_UpArrow, co)
        case .bottomHalf: return Shortcut(kVK_DownArrow, co)
        case .topLeft: return Shortcut(kVK_ANSI_U, co)
        case .topRight: return Shortcut(kVK_ANSI_I, co)
        case .bottomLeft: return Shortcut(kVK_ANSI_J, co)
        case .bottomRight: return Shortcut(kVK_ANSI_K, co)
        case .leftThird: return Shortcut(kVK_ANSI_D, co)
        case .centerThird: return Shortcut(kVK_ANSI_F, co)
        case .rightThird: return Shortcut(kVK_ANSI_G, co)
        case .leftTwoThirds: return Shortcut(kVK_ANSI_E, co)
        case .rightTwoThirds: return Shortcut(kVK_ANSI_T, co)
        case .maximize: return Shortcut(kVK_Return, co)
        case .center: return Shortcut(kVK_ANSI_C, co)
        case .restore: return Shortcut(kVK_Delete, co)
        case .nextDisplay: return Shortcut(kVK_RightArrow, co | cmdKey)
        case .previousDisplay: return Shortcut(kVK_LeftArrow, co | cmdKey)
        case .showDesktop: return Shortcut(kVK_ANSI_D, co | cmdKey)
        case .screenshot: return Shortcut(kVK_ANSI_S, cmdKey | shiftKey) // like Win+Shift+S
        }
    }

    static let groups: [SnapGroup] = [
        SnapGroup(title: "Halves", actions: [.leftHalf, .rightHalf, .topHalf, .bottomHalf]),
        SnapGroup(title: "Quarters", actions: [.topLeft, .topRight, .bottomLeft, .bottomRight]),
        SnapGroup(title: "Thirds", actions: [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds]),
        SnapGroup(title: "Size & Position", actions: [.maximize, .center, .restore]),
        SnapGroup(title: "Displays", actions: [.nextDisplay, .previousDisplay]),
        SnapGroup(title: "Desktop", actions: [.showDesktop, .screenshot]),
    ]
}

struct SnapGroup: Identifiable {
    let title: String
    let actions: [SnapAction]
    var id: String { title }
}

// MARK: - Shortcut

struct Shortcut: Hashable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier mask

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init(_ keyCode: Int, _ modifiers: Int) {
        self.init(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers))
    }

    /// Builds a shortcut from a key event. Requires a modifier (except for F-keys).
    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.command) { m |= UInt32(cmdKey) }
        let code = UInt32(event.keyCode)
        let isFKey = KeyNames.isFunctionKey(code)
        if !isFKey && (m == 0 || m == UInt32(shiftKey)) { return nil }
        self.init(keyCode: code, modifiers: m)
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }

    var menuKeyEquivalent: String? { KeyNames.menuEquivalent(for: keyCode) }
}

// MARK: - Key names (respects the current keyboard layout, e.g. Swiss German)

enum KeyNames {
    static let functionKeys: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    static let special: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Tab: "⇥", kVK_Space: "Space", kVK_Escape: "⎋",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    static func isFunctionKey(_ code: UInt32) -> Bool { functionKeys.contains(Int(code)) }

    static func name(for code: UInt32) -> String {
        if let s = special[Int(code)] { return s }
        if let i = functionKeys.firstIndex(of: Int(code)) { return "F\(i + 1)" }
        return translate(code)?.uppercased() ?? "#\(code)"
    }

    static func menuEquivalent(for code: UInt32) -> String? {
        func fn(_ c: Int) -> String { String(Character(UnicodeScalar(UInt16(c))!)) }
        switch Int(code) {
        case kVK_LeftArrow: return fn(NSLeftArrowFunctionKey)
        case kVK_RightArrow: return fn(NSRightArrowFunctionKey)
        case kVK_UpArrow: return fn(NSUpArrowFunctionKey)
        case kVK_DownArrow: return fn(NSDownArrowFunctionKey)
        case kVK_Return: return "\r"
        case kVK_Delete: return "\u{8}"
        case kVK_ForwardDelete: return fn(NSDeleteFunctionKey)
        case kVK_Tab: return "\t"
        case kVK_Space: return " "
        case kVK_Escape: return "\u{1b}"
        case kVK_Home: return fn(NSHomeFunctionKey)
        case kVK_End: return fn(NSEndFunctionKey)
        case kVK_PageUp: return fn(NSPageUpFunctionKey)
        case kVK_PageDown: return fn(NSPageDownFunctionKey)
        default:
            if let i = functionKeys.firstIndex(of: Int(code)) { return fn(NSF1FunctionKey + i) }
            return translate(code)?.lowercased()
        }
    }

    static func translate(_ code: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        let maxLength = 4
        var chars = [UniChar](repeating: 0, count: maxLength)
        let status: OSStatus = data.withUnsafeBytes { buffer in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                  UInt32(LMGetKbdType()), OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),
                                  &deadKeyState, maxLength, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length)
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
    }
}
