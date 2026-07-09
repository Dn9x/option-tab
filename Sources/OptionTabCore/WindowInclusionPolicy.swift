public enum WindowRole: Equatable, Sendable {
    case window
    case sheet
    case dialog
    case unknown(String)
}

public struct WindowInclusionPolicy: Sendable {
    public init() {}

    public func includes(role: WindowRole?, isMinimized: Bool) -> Bool {
        role == .window
    }
}
