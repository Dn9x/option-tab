import AppKit
import ApplicationServices
import OptionTabCore

if CommandLine.arguments.contains("--diagnose-windows") {
    let trusted = AXIsProcessTrusted()
    let provider = AccessibilityWindowProvider()
    let model = WindowSwitchingModel()
    let groups = provider.windowGroups()
    let visibleItems = model.visibleItems(from: groups.map(\.snapshot))
    let diagnostics = RuntimeDiagnostics(
        accessibilityTrusted: trusted,
        eventTapAvailable: EventTapController.canCreateEventTapForDiagnostics(),
        bundleIdentifier: Bundle.main.bundleIdentifier ?? "unknown",
        bundlePath: Bundle.main.bundlePath,
        visibleWindowCount: visibleItems.count
    )
    print(diagnostics.logText(), terminator: "")
    let visibleIDs = Set(visibleItems.map(\.window.id))

    for group in groups {
        let visibleWindows = group.snapshot.windows.filter { visibleIDs.contains($0.id) }
        guard !visibleWindows.isEmpty else { continue }
        print("\(group.snapshot.appName) [\(group.snapshot.bundleIdentifier)] windows=\(visibleWindows.count)")
        for window in visibleWindows {
            print("  - \(window.title)")
        }
    }
    exit(0)
}

if CommandLine.arguments.contains("--demo-overlay") {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    print("demoMouseLocation=\(NSEvent.mouseLocation)")
    for (index, screen) in NSScreen.screens.enumerated() {
        print("demoScreen[\(index)]=\(screen.visibleFrame)")
    }

    let chrome = AppWindowGroup(
        bundleIdentifier: "com.google.Chrome",
        appName: "Google Chrome",
        windows: [
            WindowSnapshot(id: 1, title: "Inbox - Work"),
            WindowSnapshot(id: 2, title: "Docs - Option-tab")
        ]
    )
    let safari = AppWindowGroup(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windows: [
            WindowSnapshot(id: 3, title: "Apple Developer"),
            WindowSnapshot(id: 4, title: "Search Results")
        ]
    )
    let model = WindowSwitchingModel()
    let session = model.startSession(with: [chrome, safari])
    let overlay = SwitcherOverlayWindowController()

    DispatchQueue.main.async {
        overlay.show(items: session.items, runtimeItems: [:], selectedWindowID: session.selected?.window.id)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        overlay.hide()
        NSApplication.shared.terminate(nil)
    }

    app.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
