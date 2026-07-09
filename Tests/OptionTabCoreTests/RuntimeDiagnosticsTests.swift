import XCTest
@testable import OptionTabCore

final class RuntimeDiagnosticsTests: XCTestCase {
    func testFormatsRuntimeDiagnosticsForLogFile() {
        let diagnostics = RuntimeDiagnostics(
            timestamp: "2026-07-09 10:55:00 +0800",
            processIdentifier: 123,
            accessibilityTrusted: true,
            eventTapAvailable: false,
            bundleIdentifier: "local.option-tab",
            bundlePath: "/tmp/Option-tab.app",
            visibleWindowCount: 3
        )

        let text = diagnostics.logText()

        XCTAssertTrue(text.contains("timestamp=2026-07-09 10:55:00 +0800"))
        XCTAssertTrue(text.contains("processIdentifier=123"))
        XCTAssertTrue(text.contains("accessibilityTrusted=true"))
        XCTAssertTrue(text.contains("eventTapAvailable=false"))
        XCTAssertTrue(text.contains("bundleIdentifier=local.option-tab"))
        XCTAssertTrue(text.contains("bundlePath=/tmp/Option-tab.app"))
        XCTAssertTrue(text.contains("visibleWindowCount=3"))
    }
}
