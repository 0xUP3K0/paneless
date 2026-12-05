// Paneless – Global keyboard shortcuts (Carbon hot keys).
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import Carbon.HIToolbox

let hotKeySignature: OSType = 0x504E_4C53 // 'PNLS'

/// Global hotkeys via Carbon (no special permission needed for the keys themselves).
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var refs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?
    var onAction: ((SnapAction) -> Void)?

    func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            guard status == noErr, hkID.signature == hotKeySignature,
                  let action = SnapAction(rawValue: Int(hkID.id)) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { HotKeyCenter.shared.onAction?(action) }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    /// Registers all shortcuts, returns the ones that failed.
    @discardableResult
    func register(_ shortcuts: [SnapAction: Shortcut]) -> Set<SnapAction> {
        unregisterAll()
        var failed = Set<SnapAction>()
        for (action, s) in shortcuts {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: hotKeySignature, id: UInt32(action.rawValue))
            let status = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let r = ref { refs.append(r) } else { failed.insert(action) }
        }
        return failed
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }
}
