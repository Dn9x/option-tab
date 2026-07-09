public enum SwitcherEventDecision: Equatable, Sendable {
    case startOrAdvance
    case advance
    case retreat
    case consume
    case finishSelection
    case cancelSelection
    case passThrough
}

public struct SwitcherEventPolicy: Sendable {
    public init() {}

    public func decision(for event: SwitcherKeyEvent, hasActiveSession: Bool) -> SwitcherEventDecision {
        switch event {
        case .optionTab:
            return .startOrAdvance
        case .next:
            return hasActiveSession ? .advance : .passThrough
        case .previous:
            return hasActiveSession ? .retreat : .passThrough
        case .swallow:
            return .consume
        case .optionReleased:
            return hasActiveSession ? .finishSelection : .passThrough
        case .cancel:
            return hasActiveSession ? .cancelSelection : .passThrough
        case .other:
            return .passThrough
        }
    }
}
