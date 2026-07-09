import AppKit
import ApplicationServices
import OptionTabCore

enum SwitcherEventResult {
    case consume
    case passThrough
}

final class EventTapController {
    private let handler: (SwitcherKeyEvent) -> SwitcherEventResult
    private let capturesNavigationEvents: Bool
    private var keyEventMapper = KeyEventMapper()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var auditEventTap: CFMachPort?
    private var auditRunLoopSource: CFRunLoopSource?
    private let rawTraceQueue = DispatchQueue(label: "local.option-tab.raw-event-trace")
    private static var activeController: EventTapController?

    init(
        capturesNavigationEvents: Bool,
        handler: @escaping (SwitcherKeyEvent) -> SwitcherEventResult
    ) {
        self.capturesNavigationEvents = capturesNavigationEvents
        self.handler = handler
    }

    func start() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        EventTapController.activeController = self
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: EventTapController.callback,
            userInfo: nil
        ) else {
            return false
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        startAuditTap(mask: mask)
        return true
    }

    private func handle(_ proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recordRawTrace(type: type, event: event, keyEvent: .other, result: .passThrough)
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyEvent = map(type: type, event: event)
        let result = handler(keyEvent)
        recordRawTrace(type: type, event: event, keyEvent: keyEvent, result: result)
        switch result {
        case .consume:
            return nil
        case .passThrough:
            return Unmanaged.passUnretained(event)
        }
    }

    private func map(type: CGEventType, event: CGEvent) -> SwitcherKeyEvent {
        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let modifiers = KeyModifiers(cgEventFlags: event.flags)
            if !capturesNavigationEvents,
               let physicalKeyCode = PhysicalKeyCode(rawValue: Int(keyCode)),
               physicalKeyCode == .tab || physicalKeyCode == .leftArrow || physicalKeyCode == .rightArrow {
                return .other
            }
            if let physicalKeyCode = PhysicalKeyCode(rawValue: Int(keyCode)) {
                return keyEventMapper.map(.keyDown(
                    keyCode: physicalKeyCode,
                    modifiers: modifiers,
                    isRepeat: isRepeat
                ))
            }
            return keyEventMapper.map(.keyDownUnknown(
                keyCode: Int(keyCode),
                modifiers: modifiers,
                isRepeat: isRepeat
            ))
        }

        if type == .keyUp {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let modifiers = KeyModifiers(cgEventFlags: event.flags)
            if !capturesNavigationEvents,
               let physicalKeyCode = PhysicalKeyCode(rawValue: Int(keyCode)),
               physicalKeyCode == .tab || physicalKeyCode == .leftArrow || physicalKeyCode == .rightArrow {
                return .other
            }
            if let physicalKeyCode = PhysicalKeyCode(rawValue: Int(keyCode)) {
                return keyEventMapper.map(.keyUp(
                    keyCode: physicalKeyCode,
                    modifiers: modifiers
                ))
            }
            return .other
        }

        if type == .flagsChanged {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if let physicalKeyCode = PhysicalKeyCode(rawValue: Int(keyCode)) {
                return keyEventMapper.map(.modifierKeyChanged(
                    keyCode: physicalKeyCode,
                    modifiers: KeyModifiers(cgEventFlags: event.flags)
                ))
            }
            return keyEventMapper.map(.flagsChanged(modifiers: KeyModifiers(cgEventFlags: event.flags)))
        }

        return .other
    }

    private func startAuditTap(mask: Int) {
        guard auditEventTap == nil,
              let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .tailAppendEventTap,
                options: .listenOnly,
                eventsOfInterest: CGEventMask(mask),
                callback: EventTapController.auditCallback,
                userInfo: nil
              ) else {
            return
        }

        auditEventTap = tap
        auditRunLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let auditRunLoopSource {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), auditRunLoopSource, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func audit(type: CGEventType, event: CGEvent) {
        guard isRelevantForTrace(type: type, event: event) else { return }
        appendTraceLine(
            path: "/tmp/option-tab-post-delivery-trace.log",
            line: "\(Date()) postDelivery type=\(type.rawValue) keyCode=\(event.getIntegerValueField(.keyboardEventKeycode)) flags=\(event.flags.rawValue) repeat=\(event.getIntegerValueField(.keyboardEventAutorepeat))\n"
        )
    }

    private func recordRawTrace(type: CGEventType, event: CGEvent, keyEvent: SwitcherKeyEvent, result: SwitcherEventResult) {
        guard keyEvent != .other || isRelevantForTrace(type: type, event: event) else { return }
        appendTraceLine(
            path: "/tmp/option-tab-raw-event-trace.log",
            line: "\(Date()) raw type=\(type.rawValue) keyCode=\(event.getIntegerValueField(.keyboardEventKeycode)) flags=\(event.flags.rawValue) repeat=\(event.getIntegerValueField(.keyboardEventAutorepeat)) mapped=\(keyEvent) result=\(result)\n"
        )
    }

    private func isRelevantForTrace(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            return true
        }
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if keyCode == PhysicalKeyCode.tab.rawValue
            || keyCode == PhysicalKeyCode.leftOption.rawValue
            || keyCode == PhysicalKeyCode.rightOption.rawValue
            || keyCode == PhysicalKeyCode.leftArrow.rawValue
            || keyCode == PhysicalKeyCode.rightArrow.rawValue {
            return true
        }
        return event.flags.contains(.maskAlternate)
    }

    private func appendTraceLine(path: String, line: String) {
        rawTraceQueue.async {
            let url = URL(fileURLWithPath: path)
            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static let callback: CGEventTapCallBack = { proxy, type, event, _ in
        activeController?.handle(proxy, type: type, event: event) ?? Unmanaged.passUnretained(event)
    }

    private static let auditCallback: CGEventTapCallBack = { _, type, event, _ in
        activeController?.audit(type: type, event: event)
        return Unmanaged.passUnretained(event)
    }

    static func canCreateEventTapForDiagnostics() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, _, event, _ in Unmanaged.passUnretained(event) },
            userInfo: nil
        ) else {
            return false
        }
        CFMachPortInvalidate(tap)
        return true
    }
}

private extension KeyModifiers {
    init(cgEventFlags: CGEventFlags) {
        var modifiers: KeyModifiers = []
        if cgEventFlags.contains(.maskAlternate) {
            modifiers.insert(.option)
        }
        if cgEventFlags.contains(.maskShift) {
            modifiers.insert(.shift)
        }
        if cgEventFlags.contains(.maskCommand) {
            modifiers.insert(.command)
        }
        if cgEventFlags.contains(.maskControl) {
            modifiers.insert(.control)
        }
        self = modifiers
    }
}
