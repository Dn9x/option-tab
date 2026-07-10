import XCTest
@testable import OptionTabCore

final class WindowSwitchingModelTests: XCTestCase {
    func testKeepsOnlyApplicationsWithMultipleWindows() {
        let chrome = AppWindowGroup(
            bundleIdentifier: "com.google.Chrome",
            appName: "Google Chrome",
            windows: [
                WindowSnapshot(id: 11, title: "Inbox"),
                WindowSnapshot(id: 12, title: "Docs")
            ]
        )
        let code = AppWindowGroup(
            bundleIdentifier: "com.microsoft.VSCode",
            appName: "Visual Studio Code",
            windows: [
                WindowSnapshot(id: 21, title: "option-tab")
            ]
        )

        let model = WindowSwitchingModel()
        let visible = model.visibleItems(from: [chrome, code])

        XCTAssertEqual(visible.map(\.window.id), [11, 12])
        XCTAssertTrue(visible.allSatisfy { $0.app.bundleIdentifier == "com.google.Chrome" })
    }

    func testCyclesThroughVisibleWindowsOneStepPerTabPress() {
        let groups = [
            AppWindowGroup(
                bundleIdentifier: "com.google.Chrome",
                appName: "Google Chrome",
                windows: [
                    WindowSnapshot(id: 11, title: "Inbox"),
                    WindowSnapshot(id: 12, title: "Docs")
                ]
            ),
            AppWindowGroup(
                bundleIdentifier: "com.apple.Safari",
                appName: "Safari",
                windows: [
                    WindowSnapshot(id: 31, title: "Apple"),
                    WindowSnapshot(id: 32, title: "Search"),
                    WindowSnapshot(id: 33, title: "Reader")
                ]
            )
        ]

        let model = WindowSwitchingModel()
        let session = model.startSession(with: groups)

        XCTAssertEqual(session.selected?.window.id, 11)
        XCTAssertEqual(session.advance().selected?.window.id, 12)
        XCTAssertEqual(session.advance().advance().selected?.window.id, 31)
        XCTAssertEqual(session.advance().advance().advance().advance().advance().selected?.window.id, 11)
    }

    func testTargetApplicationWithSingleWindowAppears() {
        let chrome = AppWindowGroup(
            bundleIdentifier: "com.google.Chrome",
            appName: "Google Chrome",
            windows: [
                WindowSnapshot(id: 11, title: "Inbox")
            ]
        )
        let code = AppWindowGroup(
            bundleIdentifier: "com.microsoft.VSCode",
            appName: "Visual Studio Code",
            windows: [
                WindowSnapshot(id: 21, title: "option-tab")
            ]
        )

        let model = WindowSwitchingModel()
        let visible = model.visibleItems(
            from: [chrome, code],
            targetBundleIdentifiers: ["com.google.Chrome"]
        )

        XCTAssertEqual(visible.map(\.window.id), [11])
        XCTAssertTrue(visible.allSatisfy { $0.app.bundleIdentifier == "com.google.Chrome" })
    }

    func testNonTargetApplicationStillRequiresMultipleWindows() {
        let chrome = AppWindowGroup(
            bundleIdentifier: "com.google.Chrome",
            appName: "Google Chrome",
            windows: [
                WindowSnapshot(id: 11, title: "Inbox")
            ]
        )
        let code = AppWindowGroup(
            bundleIdentifier: "com.microsoft.VSCode",
            appName: "Visual Studio Code",
            windows: [
                WindowSnapshot(id: 21, title: "option-tab")
            ]
        )

        let model = WindowSwitchingModel()
        let visible = model.visibleItems(
            from: [chrome, code],
            targetBundleIdentifiers: ["com.google.Chrome"]
        )

        XCTAssertFalse(visible.contains(where: { $0.app.bundleIdentifier == "com.microsoft.VSCode" }))
    }

    func testEmptyTargetSetBehavesLikeExistingFilter() {
        let chrome = AppWindowGroup(
            bundleIdentifier: "com.google.Chrome",
            appName: "Google Chrome",
            windows: [
                WindowSnapshot(id: 11, title: "Inbox")
            ]
        )
        let safari = AppWindowGroup(
            bundleIdentifier: "com.apple.Safari",
            appName: "Safari",
            windows: [
                WindowSnapshot(id: 31, title: "Apple"),
                WindowSnapshot(id: 32, title: "Search")
            ]
        )

        let model = WindowSwitchingModel()
        let visible = model.visibleItems(from: [chrome, safari], targetBundleIdentifiers: [])

        XCTAssertEqual(visible.map(\.window.id), [31, 32])
    }
}
