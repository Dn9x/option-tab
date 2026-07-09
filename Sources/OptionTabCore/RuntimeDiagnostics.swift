public struct RuntimeDiagnostics: Equatable, Sendable {
    public let timestamp: String
    public let processIdentifier: Int
    public let accessibilityTrusted: Bool
    public let eventTapAvailable: Bool
    public let bundleIdentifier: String
    public let bundlePath: String
    public let visibleWindowCount: Int
    public let eventTapStarted: Bool
    public let lastKeyEvent: String
    public let lastDecision: String

    public init(
        timestamp: String = "",
        processIdentifier: Int = -1,
        accessibilityTrusted: Bool,
        eventTapAvailable: Bool,
        bundleIdentifier: String,
        bundlePath: String,
        visibleWindowCount: Int,
        eventTapStarted: Bool = false,
        lastKeyEvent: String = "none",
        lastDecision: String = "none"
    ) {
        self.timestamp = timestamp
        self.processIdentifier = processIdentifier
        self.accessibilityTrusted = accessibilityTrusted
        self.eventTapAvailable = eventTapAvailable
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.visibleWindowCount = visibleWindowCount
        self.eventTapStarted = eventTapStarted
        self.lastKeyEvent = lastKeyEvent
        self.lastDecision = lastDecision
    }

    public func logText() -> String {
        [
            "timestamp=\(timestamp)",
            "processIdentifier=\(processIdentifier)",
            "accessibilityTrusted=\(accessibilityTrusted)",
            "eventTapAvailable=\(eventTapAvailable)",
            "bundleIdentifier=\(bundleIdentifier)",
            "bundlePath=\(bundlePath)",
            "visibleWindowCount=\(visibleWindowCount)",
            "eventTapStarted=\(eventTapStarted)",
            "lastKeyEvent=\(lastKeyEvent)",
            "lastDecision=\(lastDecision)"
        ].joined(separator: "\n") + "\n"
    }
}
