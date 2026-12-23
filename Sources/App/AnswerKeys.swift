import AppKit
import Carbon.HIToolbox

/// Return and Escape answer an open question from any app. The system hands over these two keys and no
/// others, and only while there is a question, so nothing else that is typed can be seen this way.
@MainActor final class AnswerKeys {
    var confirm: () -> Void = {}, cancel: () -> Void = {}
    private var refs = [EventHotKeyRef](), handler: EventHandlerRef?
    var active = false {
        didSet {
            guard active != oldValue else { return }
            for r in refs { UnregisterEventHotKey(r) }
            refs = []
            guard active else { return }
            listen()
            for (id, code) in [(1, kVK_Return), (1, kVK_ANSI_KeypadEnter), (2, kVK_Escape)] {
                var ref: EventHotKeyRef?
                let name = EventHotKeyID(signature: 0x5355_4752, id: UInt32(id))
                if RegisterEventHotKey(UInt32(code), 0, name, GetApplicationEventTarget(), 0, &ref) == noErr,
                    let ref
                {
                    refs.append(ref)
                }
            }
        }
    }
    private func listen() {
        guard handler == nil else { return }
        var kind = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &id)
                let keys = Unmanaged<AnswerKeys>.fromOpaque(context!).takeUnretainedValue()
                MainActor.assumeIsolated { id.id == 1 ? keys.confirm() : keys.cancel() }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
