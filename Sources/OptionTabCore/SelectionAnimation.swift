public struct SelectionAnimation: Equatable, Sendable {
    public let name: String
    public let duration: Double
    public let xOffset: Double
    public let scale: Double
    public let yOffset: Double
    public let rotationDegrees: Double
    public let settleScale: Double
}

public struct SelectionAnimationPlanner: Sendable {
    public static let variants: [SelectionAnimation] = [
        SelectionAnimation(name: "eager-bounce", duration: 0.20, xOffset: -2, scale: 1.14, yOffset: -9, rotationDegrees: -4.5, settleScale: 0.96),
        SelectionAnimation(name: "curious-hop", duration: 0.26, xOffset: 4, scale: 1.09, yOffset: -14, rotationDegrees: 3.5, settleScale: 0.98),
        SelectionAnimation(name: "shy-nudge", duration: 0.22, xOffset: -7, scale: 1.05, yOffset: -4, rotationDegrees: -7.0, settleScale: 0.99),
        SelectionAnimation(name: "proud-pop", duration: 0.18, xOffset: 1, scale: 1.17, yOffset: -7, rotationDegrees: 1.5, settleScale: 0.94)
    ]

    public init() {}

    public func animation(forStep step: Int, seed: Int) -> SelectionAnimation {
        Self.variants[abs(step * 2 + seed) % Self.variants.count]
    }

    public func randomAnimation() -> SelectionAnimation {
        Self.variants.randomElement() ?? Self.variants[0]
    }
}

public struct SelectionAnimationSequence: Sendable {
    private var state: UInt64
    private var lastIndex: Int?

    public init() {
        self.state = UInt64.random(in: UInt64.min...UInt64.max)
    }

    public init(seed: Int) {
        self.state = UInt64(bitPattern: Int64(seed))
    }

    public mutating func next() -> SelectionAnimation {
        let count = SelectionAnimationPlanner.variants.count
        var index = Int(nextRandom() % UInt64(count))
        if count > 1, index == lastIndex {
            index = Int(nextRandom() % UInt64(count - 1))
            if let lastIndex, index >= lastIndex {
                index += 1
            }
        }
        lastIndex = index
        return SelectionAnimationPlanner.variants[index]
    }

    private mutating func nextRandom() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58476D1CE4E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D049BB133111EB
        return mixed ^ (mixed >> 31)
    }
}
