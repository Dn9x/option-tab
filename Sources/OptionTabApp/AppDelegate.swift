import AppKit
import ApplicationServices
import OptionTabCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissionsMonitor = PermissionsMonitor()
    private let targetApplicationStore = TargetApplicationStore()
    private let windowDiscoveryService = WindowDiscoveryService()
    private let windowRaiser = WindowRaiser()
    private let model = WindowSwitchingModel()
    private let eventPolicy = SwitcherEventPolicy()
    private let overlay = SwitcherOverlayWindowController()
    private let sessionPreparationQueue = DispatchQueue(label: "local.option-tab.session-preparation")
    private let eventTraceQueue = DispatchQueue(label: "local.option-tab.event-trace")
    private var eventTap: EventTapController?
    private var eventTapStarted = false
    private var lastKeyEvent = "none"
    private var lastDecision = "none"
    private var statusItem: NSStatusItem?
    private var permissionRetryTimer: Timer?
    private var hasShownPermissionWarning = false
    private var activeSession: WindowSwitchingSession?
    private var isPreparingSession = false
    private var preparationGeneration = 0
    private var queuedSelectionOffset = 0
    private var finishWhenPrepared = false
    private var cancelWhenPrepared = false
    private var runtimeItemsByWindowID: [Int: RuntimeWindowItem] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        requestAccessibilityPermission()
        permissionsMonitor.delegate = self
        permissionsMonitor.startPolling()
        permissionsMonitor.requestScreenRecordingAccess()
        try? FileManager.default.removeItem(atPath: "/tmp/option-tab-event-trace.log")
        try? FileManager.default.removeItem(atPath: "/tmp/option-tab-raw-event-trace.log")
        try? FileManager.default.removeItem(atPath: "/tmp/option-tab-post-delivery-trace.log")
        try? FileManager.default.removeItem(atPath: "/tmp/option-tab-animation-trace.log")

        let tap = EventTapController(capturesNavigationEvents: true) { [weak self] event in
            self?.handle(event) ?? .passThrough
        }
        eventTap = tap

        startEventTapIfPossible(showWarning: true)
    }

    private func installStatusItem() {
        let item: NSStatusItem
        if let existing = statusItem {
            item = existing
        } else {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.title = "⌥⇥"
            item.button?.toolTip = "Option+Tab window switcher. Cross-Space discovery uses Screen Recording permission for whitelisted apps."
            statusItem = item
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Option-tab is running", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(screenRecordingStatusItem())
        menu.addItem(NSMenuItem(title: "Request Screen Recording", action: #selector(requestScreenRecording), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Screen Recording Settings", action: #selector(openScreenRecordingSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(crossSpaceTargetsMenuItem())
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Open Accessibility Settings", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Input Monitoring Settings", action: #selector(openInputMonitoringSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Option-tab", action: #selector(quit), keyEquivalent: "q"))
        item.menu = menu
    }

    private func screenRecordingStatusItem() -> NSMenuItem {
        let state = permissionsMonitor.isScreenRecordingGranted ? "granted" : "not granted"
        return NSMenuItem(title: "Screen Recording: \(state)", action: nil, keyEquivalent: "")
    }

    private func crossSpaceTargetsMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Cross-Space Targets", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for target in targetApplicationStore.currentTargets() {
            let targetItem = NSMenuItem(title: target, action: #selector(removeTarget(_:)), keyEquivalent: "")
            targetItem.state = .on
            targetItem.representedObject = target
            submenu.addItem(targetItem)
        }

        if submenu.items.isEmpty {
            let emptyItem = NSMenuItem(title: "No targets configured", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        }

        submenu.addItem(NSMenuItem.separator())

        let frontmost = NSWorkspace.shared.frontmostApplication
        let ownBundleID = Bundle.main.bundleIdentifier ?? "local.option-tab"
        let frontmostID = frontmost?.bundleIdentifier
        let canAdd: Bool
        let addTitle: String
        if let frontmostID, frontmostID != ownBundleID, !targetApplicationStore.isTarget(bundleIdentifier: frontmostID) {
            canAdd = true
            let appName = frontmost?.localizedName ?? frontmostID
            addTitle = "Add Current App: \(appName)"
        } else if let frontmostID, targetApplicationStore.isTarget(bundleIdentifier: frontmostID) {
            canAdd = false
            let appName = frontmost?.localizedName ?? frontmostID
            addTitle = "Current app (\(appName)) is already a target"
        } else {
            canAdd = false
            addTitle = "Add Current App"
        }
        let addItem = NSMenuItem(title: addTitle, action: #selector(addCurrentTarget(_:)), keyEquivalent: "")
        addItem.isEnabled = canAdd
        addItem.representedObject = frontmostID
        submenu.addItem(addItem)

        item.submenu = submenu
        return item
    }

    @objc private func requestScreenRecording() {
        permissionsMonitor.requestScreenRecordingAccess()
        installStatusItem()
    }

    @objc private func openScreenRecordingSettings() {
        permissionsMonitor.openScreenRecordingSettings()
    }

    @objc private func removeTarget(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        targetApplicationStore.removeTarget(bundleID)
        installStatusItem()
    }

    @objc private func addCurrentTarget(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        targetApplicationStore.addTarget(bundleID)
        installStatusItem()
    }

    @objc private func openAccessibilitySettings() {
        openSystemSettings(anchor: "Privacy_Accessibility")
    }

    @objc private func openInputMonitoringSettings() {
        openSystemSettings(anchor: "Privacy_ListenEvent")
    }

    private func openSystemSettings(anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func startEventTapIfPossible(showWarning: Bool) {
        guard !eventTapStarted else {
            writeRuntimeDiagnostics(includeWindowReport: false)
            return
        }

        eventTapStarted = eventTap?.start() ?? false
        writeRuntimeDiagnostics(includeWindowReport: false)

        if eventTapStarted {
            permissionRetryTimer?.invalidate()
            permissionRetryTimer = nil
            return
        }

        schedulePermissionRetry()
        if showWarning, !hasShownPermissionWarning {
            hasShownPermissionWarning = true
            showPermissionWarning()
        }
    }

    private func schedulePermissionRetry() {
        guard permissionRetryTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.startEventTapIfPossible(showWarning: false)
        }
        timer.tolerance = 0.3
        permissionRetryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func handle(_ event: SwitcherKeyEvent) -> SwitcherEventResult {
        lastKeyEvent = String(describing: event)
        let hasSwitcherWork = activeSession != nil || isPreparingSession
        let decision = eventPolicy.decision(for: event, hasActiveSession: hasSwitcherWork)
        lastDecision = String(describing: decision)
        recordEventTrace(event: event, decision: decision, hasSwitcherWork: hasSwitcherWork)

        switch decision {
        case .startOrAdvance:
            return enqueueOptionTab()
        case .advance:
            return enqueueSelectionMove(offset: 1)
        case .retreat:
            return enqueueSelectionMove(offset: -1)
        case .consume:
            return .consume
        case .finishSelection:
            return enqueueFinishSelection()
        case .cancelSelection:
            return enqueueCancelSelection()
        case .passThrough:
            return .passThrough
        }
    }

    private func enqueueOptionTab() -> SwitcherEventResult {
        if activeSession != nil {
            DispatchQueue.main.async { [weak self] in
                self?.advanceSelection()
            }
            return .consume
        }

        if isPreparingSession {
            queuedSelectionOffset += 1
            lastDecision = "queuedAdvanceWhilePreparing:\(queuedSelectionOffset)"
            return .consume
        }

        startPreparingSession()
        return .consume
    }

    private func enqueueSelectionMove(offset: Int) -> SwitcherEventResult {
        if activeSession != nil {
            DispatchQueue.main.async { [weak self] in
                if offset > 0 {
                    self?.advanceSelection()
                } else {
                    self?.retreatSelection()
                }
            }
            return .consume
        }

        if isPreparingSession {
            queuedSelectionOffset += offset
            lastDecision = "queuedMoveWhilePreparing:\(queuedSelectionOffset)"
            return .consume
        }

        return .passThrough
    }

    private func enqueueFinishSelection() -> SwitcherEventResult {
        if activeSession != nil {
            DispatchQueue.main.async { [weak self] in
                self?.finishSelection()
            }
            return .consume
        }

        if isPreparingSession {
            finishWhenPrepared = true
            lastDecision = "finishQueuedWhilePreparing"
            return .consume
        }

        return .passThrough
    }

    private func enqueueCancelSelection() -> SwitcherEventResult {
        if activeSession != nil {
            DispatchQueue.main.async { [weak self] in
                self?.cancelSelection()
            }
            return .consume
        }

        if isPreparingSession {
            cancelWhenPrepared = true
            lastDecision = "cancelQueuedWhilePreparing"
            return .consume
        }

        return .passThrough
    }

    private func startPreparingSession() {
        isPreparingSession = true
        queuedSelectionOffset = 0
        finishWhenPrepared = false
        cancelWhenPrepared = false
        preparationGeneration += 1
        let generation = preparationGeneration
        lastDecision = "preparing"

        sessionPreparationQueue.async { [weak self] in
            guard let self else { return }
            let runtimeGroups = self.windowDiscoveryService.windowGroups(
                targetBundleIdentifiers: Set(self.targetApplicationStore.currentTargets()),
                screenRecordingGranted: self.permissionsMonitor.isScreenRecordingGranted
            )
            DispatchQueue.main.async {
                self.completePreparedSession(runtimeGroups, generation: generation)
            }
        }
    }

    private func completePreparedSession(_ runtimeGroups: [RuntimeWindowGroup], generation: Int) {
        guard isPreparingSession, generation == preparationGeneration else { return }
        isPreparingSession = false

        if cancelWhenPrepared {
            clearPreparationState()
            lastDecision = "cancelledBeforeShow"
            return
        }

        let groups = runtimeGroups.map(\.snapshot)
        let targets = Set(targetApplicationStore.currentTargets())
        var session = model.startSession(with: groups, targetBundleIdentifiers: targets)
        guard !session.items.isEmpty else {
            clearPreparationState()
            lastDecision = "noVisibleItems"
            return
        }

        if queuedSelectionOffset > 0 {
            for _ in 0..<queuedSelectionOffset {
                session = session.advance()
            }
        } else if queuedSelectionOffset < 0 {
            for _ in 0..<abs(queuedSelectionOffset) {
                session = session.retreat()
            }
        }

        runtimeItemsByWindowID = Dictionary(
            uniqueKeysWithValues: runtimeGroups.flatMap(\.windows).map { ($0.snapshot.id, $0) }
        )
        activeSession = session
        overlay.show(items: session.items, runtimeItems: runtimeItemsByWindowID, selectedWindowID: session.selected?.window.id)
        lastDecision = "shown:\(session.items.count)"

        let shouldFinish = finishWhenPrepared
        clearPreparationState()
        if shouldFinish {
            finishSelection()
        }
    }

    private func clearPreparationState() {
        queuedSelectionOffset = 0
        finishWhenPrepared = false
        cancelWhenPrepared = false
    }

    private func recordEventTrace(event: SwitcherKeyEvent, decision: SwitcherEventDecision, hasSwitcherWork: Bool) {
        guard event != .other else { return }
        let line = [
            Date().description,
            "event=\(event)",
            "decision=\(decision)",
            "active=\(activeSession != nil)",
            "preparing=\(isPreparingSession)",
            "busy=\(hasSwitcherWork)",
            "queuedOffset=\(queuedSelectionOffset)"
        ].joined(separator: " ") + "\n"

        eventTraceQueue.async {
            let url = URL(fileURLWithPath: "/tmp/option-tab-event-trace.log")
            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private func advanceSelection() {
        guard let session = activeSession else { return }
        let nextSession = session.advance()
        activeSession = nextSession
        overlay.select(windowID: nextSession.selected?.window.id)
        lastDecision = "advanced:\(nextSession.selected?.window.id ?? -1)"
    }

    private func retreatSelection() {
        guard let session = activeSession else { return }
        let nextSession = session.retreat()
        activeSession = nextSession
        overlay.select(windowID: nextSession.selected?.window.id)
        lastDecision = "retreated:\(nextSession.selected?.window.id ?? -1)"
    }

    private func finishSelection() {
        guard let selected = activeSession?.selected,
              let runtimeItem = runtimeItemsByWindowID[selected.window.id] else {
            cancelSelection()
            return
        }

        overlay.hideImmediate(relinquishingKey: true)
        activeSession = nil
        runtimeItemsByWindowID.removeAll()
        windowRaiser.raise(runtimeItem)
    }

    private func cancelSelection() {
        overlay.hide()
        activeSession = nil
        runtimeItemsByWindowID.removeAll()
    }

    private func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func writeRuntimeDiagnostics(includeWindowReport: Bool) {
        let diagnostics = RuntimeDiagnostics(
            timestamp: Date().description,
            processIdentifier: Int(ProcessInfo.processInfo.processIdentifier),
            accessibilityTrusted: AXIsProcessTrusted(),
            eventTapAvailable: EventTapController.canCreateEventTapForDiagnostics(),
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "unknown",
            bundlePath: Bundle.main.bundlePath,
            visibleWindowCount: -1,
            eventTapStarted: eventTapStarted,
            lastKeyEvent: lastKeyEvent,
            lastDecision: lastDecision
        )
        try? diagnostics.logText().write(
            to: URL(fileURLWithPath: "/tmp/option-tab-runtime-status.log"),
            atomically: true,
            encoding: .utf8
        )
        if includeWindowReport {
            let placeholder = diagnostics.logText() + "windowReport=disabled-at-startup\n"
            try? placeholder.write(
                to: URL(fileURLWithPath: "/tmp/option-tab-window-report.log"),
                atomically: true,
                encoding: .utf8
            )
        }
    }

    private func showPermissionWarning() {
        let alert = NSAlert()
        alert.messageText = "Option-tab needs Accessibility and Input Monitoring permissions"
        alert.informativeText = "Open System Settings > Privacy & Security, grant permissions to this app, then launch it again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Accessibility")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            openAccessibilitySettings()
        }
    }
}

extension AppDelegate: PermissionsMonitorDelegate {
    func permissionsMonitor(
        _ monitor: PermissionsMonitor,
        accessibilityGranted: Bool,
        screenRecordingGranted: Bool
    ) {
        installStatusItem()
    }

    func permissionsMonitorScreenRecordingChanged(_ monitor: PermissionsMonitor) {
        installStatusItem()
    }
}
