public struct ScreenPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct ScreenFrame: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func contains(_ point: ScreenPoint) -> Bool {
        point.x >= x
            && point.x <= x + width
            && point.y >= y
            && point.y <= y + height
    }
}

public struct OverlayFrame: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
}

public struct OverlayItemMetrics: Equatable, Sendable {
    public let itemWidth: Double
    public let itemHeight: Double
    public let spacing: Double
    public let horizontalInset: Double
    public let totalContentWidth: Double
}

public struct OverlayLayout: Sendable {
    public init() {}

    public func overlayFrame(itemCount: Int, screens: [ScreenFrame], pointer: ScreenPoint) -> OverlayFrame {
        let screen = screens.first(where: { $0.contains(pointer) })
            ?? screens.first
            ?? ScreenFrame(x: 0, y: 0, width: 1280, height: 800)

        let metrics = itemMetrics(itemCount: itemCount, containerWidth: screen.width - 80)
        let width = max(240, metrics.totalContentWidth)
        let height = metrics.itemHeight + 50

        return OverlayFrame(
            x: screen.midX - width / 2,
            y: screen.midY - height / 2,
            width: width,
            height: height
        )
    }

    public func itemMetrics(itemCount: Int, containerWidth: Double) -> OverlayItemMetrics {
        let count = max(itemCount, 1)
        let horizontalInset = 18.0
        let spacing = itemCount > 10 ? 8.0 : 12.0
        let maxItemWidth = 140.0
        let minItemWidth = 64.0
        let maxItemHeight = 140.0
        let minItemHeight = 72.0

        let maxAvailable = max(containerWidth - horizontalInset * 2 - spacing * Double(max(count - 1, 0)), 1)
        let idealItemWidth = min(maxItemWidth, maxAvailable / Double(count))
        let itemWidth = max(minItemWidth, idealItemWidth)
        let itemHeight = max(minItemHeight, min(maxItemHeight, itemWidth * 0.95 + 24))

        return OverlayItemMetrics(
            itemWidth: itemWidth,
            itemHeight: itemHeight,
            spacing: spacing,
            horizontalInset: horizontalInset,
            totalContentWidth: horizontalInset * 2 + itemWidth * Double(count) + spacing * Double(max(count - 1, 0))
        )
    }
}
