import AppKit
import Carbon
import Foundation

/// Registers and manages the global `Option+Tab` Carbon hotkey.
///
/// Carbon's `RegisterEventHotKey` fires even when another app is frontmost and only
/// requires Accessibility permission (not Input Monitoring).
final class HotKeyService {

    var onHotKeyPressed: (() -> Void)?
    var onShiftHotKeyPressed: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var shiftHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    private let hotKeyID = EventHotKeyID(signature: fourCharCode("OPTB"), id: 1)
    private let shiftHotKeyID = EventHotKeyID(signature: fourCharCode("OPTB"), id: 2)

    deinit {
        unregister()
    }

    /// Registers `Option+Tab` and `Option+Shift+Tab` with the Carbon Event Manager.
    @discardableResult
    func register() -> Bool {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passRetained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let ptr = userData else { return OSStatus(eventNotHandledErr) }
                let service = Unmanaged<HotKeyService>.fromOpaque(ptr).takeUnretainedValue()
                service.handleHotKeyEvent(event)
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        guard status == noErr else {
            Unmanaged<HotKeyService>.fromOpaque(selfPtr).release()
            return false
        }

        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_Tab),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        let shiftRegisterStatus = RegisterEventHotKey(
            UInt32(kVK_Tab),
            UInt32(optionKey | shiftKey),
            shiftHotKeyID,
            GetApplicationEventTarget(),
            0,
            &shiftHotKeyRef
        )

        return registerStatus == noErr && shiftRegisterStatus == noErr
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let ref = shiftHotKeyRef {
            UnregisterEventHotKey(ref)
            shiftHotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func handleHotKeyEvent(_ event: EventRef?) {
        var receivedID = EventHotKeyID()
        GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &receivedID
        )

        switch receivedID.id {
        case hotKeyID.id:
            onHotKeyPressed?()
        case shiftHotKeyID.id:
            onShiftHotKeyPressed?()
        default:
            break
        }
    }
}

private func fourCharCode(_ string: String) -> OSType {
    var result: OSType = 0
    for char in string.utf8 {
        result = (result << 8) + OSType(char)
    }
    return result
}
