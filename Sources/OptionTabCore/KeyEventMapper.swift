public struct KeyModifiers: OptionSet, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let option = KeyModifiers(rawValue: 1 << 0)
    public static let shift = KeyModifiers(rawValue: 1 << 1)
    public static let command = KeyModifiers(rawValue: 1 << 2)
    public static let control = KeyModifiers(rawValue: 1 << 3)
}

public enum PhysicalKeyCode: Int, Equatable, Sendable {
    case tab = 48
    case escape = 53
    case leftOption = 58
    case rightOption = 61
    case leftArrow = 123
    case rightArrow = 124
}

public enum RawKeyEvent: Equatable, Sendable {
    case keyDown(keyCode: PhysicalKeyCode, modifiers: KeyModifiers, isRepeat: Bool)
    case keyUp(keyCode: PhysicalKeyCode, modifiers: KeyModifiers)
    case keyDownUnknown(keyCode: Int, modifiers: KeyModifiers, isRepeat: Bool)
    case flagsChanged(modifiers: KeyModifiers)
    case modifierKeyChanged(keyCode: PhysicalKeyCode, modifiers: KeyModifiers)
}

public enum SwitcherKeyEvent: Equatable, Sendable {
    case optionTab
    case optionReleased
    case cancel
    case previous
    case next
    case swallow
    case other
}

public struct KeyEventMapper: Sendable {
    private var wasOptionDown = false
    private var tabChordActive = false

    public init() {}

    public mutating func map(_ event: RawKeyEvent) -> SwitcherKeyEvent {
        switch event {
        case let .keyDown(keyCode, modifiers, isRepeat):
            wasOptionDown = modifiers.contains(.option)
            if modifiers.contains(.option), keyCode == .tab {
                tabChordActive = true
                return isRepeat ? .swallow : .optionTab
            }
            if tabChordActive, keyCode == .tab {
                return .swallow
            }
            if modifiers.contains(.option), keyCode == .leftArrow {
                return .previous
            }
            if modifiers.contains(.option), keyCode == .rightArrow {
                return .next
            }
            if keyCode == .escape {
                return .cancel
            }
            return .other

        case let .keyUp(keyCode, modifiers):
            wasOptionDown = modifiers.contains(.option)
            if keyCode == .tab, tabChordActive {
                tabChordActive = false
                return .swallow
            }
            if modifiers.contains(.option), keyCode == .tab {
                return .swallow
            }
            return .other

        case let .keyDownUnknown(_, modifiers, _):
            wasOptionDown = modifiers.contains(.option)
            return .other

        case let .flagsChanged(modifiers):
            let optionDown = modifiers.contains(.option)
            defer { wasOptionDown = optionDown }
            return wasOptionDown && !optionDown ? .optionReleased : .other

        case let .modifierKeyChanged(keyCode, modifiers):
            let optionDown = modifiers.contains(.option)
            defer { wasOptionDown = optionDown }
            if (keyCode == .leftOption || keyCode == .rightOption), !optionDown {
                return .optionReleased
            }
            return wasOptionDown && !optionDown ? .optionReleased : .other
        }
    }
}
