import AppKit
import Carbon

enum GlobalShortcutAction: Int {
    case optionTab = 1
    case previous = 2
    case next = 3
}

final class GlobalShortcutController {
    private let handler: (GlobalShortcutAction) -> Void
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private static weak var activeController: GlobalShortcutController?

    init(handler: @escaping (GlobalShortcutAction) -> Void) {
        self.handler = handler
    }

    deinit {
        hotKeyRefs.forEach { ref in
            if let ref {
                UnregisterEventHotKey(ref)
            }
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    func start() -> Bool {
        Self.activeController = self

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let installStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            Self.hotKeyCallback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        guard installStatus == noErr else { return false }

        hotKeyRefs = [
            registerHotKey(keyCode: UInt32(kVK_Tab), modifiers: UInt32(optionKey), action: .optionTab),
            registerHotKey(keyCode: UInt32(kVK_LeftArrow), modifiers: UInt32(optionKey), action: .previous),
            registerHotKey(keyCode: UInt32(kVK_RightArrow), modifiers: UInt32(optionKey), action: .next)
        ]

        return !hotKeyRefs.contains(where: { $0 == nil })
    }

    private func registerHotKey(keyCode: UInt32, modifiers: UInt32, action: GlobalShortcutAction) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: fourCharCode("OpTb"), id: UInt32(action.rawValue))
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        return status == noErr ? ref : nil
    }

    private func handle(event: EventRef?) {
        guard let event else { return }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr,
              hotKeyID.signature == fourCharCode("OpTb"),
              let action = GlobalShortcutAction(rawValue: Int(hotKeyID.id)) else {
            return
        }
        handler(action)
    }

    private static let hotKeyCallback: EventHandlerUPP = { _, event, _ in
        GlobalShortcutController.activeController?.handle(event: event)
        return noErr
    }
}

private func fourCharCode(_ string: String) -> OSType {
    string.utf8.reduce(0) { ($0 << 8) + OSType($1) }
}
