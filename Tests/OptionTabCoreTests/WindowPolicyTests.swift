import XCTest
@testable import OptionTabCore

final class WindowPolicyTests: XCTestCase {
    func testIncludesMinimizedWindowsBecauseTheyAreStillOpenWindows() {
        let policy = WindowInclusionPolicy()

        XCTAssertTrue(policy.includes(role: WindowRole.window, isMinimized: true))
    }

    func testExcludesNonWindowAccessibilityElements() {
        let policy = WindowInclusionPolicy()

        XCTAssertFalse(policy.includes(role: WindowRole.sheet, isMinimized: false))
        XCTAssertFalse(policy.includes(role: nil, isMinimized: false))
    }
}
