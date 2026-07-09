import XCTest
@testable import OptionTabCore

final class OverlayLayoutTests: XCTestCase {
    func testCentersOverlayOnScreenContainingPointer() {
        let layout = OverlayLayout()
        let left = ScreenFrame(x: 0, y: 0, width: 1000, height: 800)
        let right = ScreenFrame(x: 1000, y: 0, width: 1200, height: 900)

        let frame = layout.overlayFrame(
            itemCount: 4,
            screens: [left, right],
            pointer: ScreenPoint(x: 1500, y: 300)
        )

        XCTAssertEqual(frame.midX, right.midX)
        XCTAssertEqual(frame.midY, right.midY)
    }

    func testKeepsOverlayWithinSelectedScreenWidth() {
        let layout = OverlayLayout()
        let screen = ScreenFrame(x: 0, y: 0, width: 500, height: 800)

        let frame = layout.overlayFrame(
            itemCount: 20,
            screens: [screen],
            pointer: ScreenPoint(x: 250, y: 400)
        )

        XCTAssertLessThanOrEqual(frame.width, 420)
    }

    func testShrinksItemWidthSoManyWindowsFitInOneRow() {
        let layout = OverlayLayout()
        let metrics = layout.itemMetrics(itemCount: 12, containerWidth: 920)

        XCTAssertLessThan(metrics.itemWidth, 124)
        XCTAssertLessThanOrEqual(metrics.totalContentWidth, 920)
    }
}
