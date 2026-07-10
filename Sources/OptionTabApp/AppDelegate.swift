import AppKit
import ApplicationServices
import OptionTabCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissionsMonitor = PermissionsMonitor()
    private let targetApplicationStore = TargetApplicationStore()
    private let windowDiscoveryService = WindowDiscoveryService()
    private let windowRaiser = WindowRaiser()
    private let model = WindowSwitchingModel()
    private let overlay = SwitcherOverlayWindowController()
    private let sessionPreparationQueue = DispatchQueue(label: "local.option-tab.session-preparation")
    private let eventTraceQueue = DispatchQueue(label: "local.option-tab.event-trace")
    private let hotKeyService = HotKeyService()
    private let optionKeyMonitor = OptionKeyMonitor()
    private let eventMonitorService = EventMonitorService()

    private var statusItem: NSStatusItem?
    private var permissionRetryTimer: Timer?
    private var hasShownPermissionWarning = false
    private var hotKeyRegistered = false

    private var activeSession: WindowSwitchingSession?
    private var isPreparingSession = false
    private var preparationGeneration = 0
    private var preparationStartTime: Date?
    private var queuedSelectionOffset = 0
    private var finishWhenPrepared = false
    private var cancelWhenPrepared = false
    private var runtimeItemsByWindowID: [Int: RuntimeWindowItem] = [:]
    private var lastDecision = "none"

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
        try? FileManager.default.removeItem(atPath: "/tmp/option-tab-raise-trace.log")

        wireHotKeyService()
        wireEventMonitorService()
        wireOptionKeyMonitor()
        optionKeyMonitor.start()
        startHotKeyIfPossible(showWarning: true)
    }

    // MARK: - Status Bar

    private func installStatusItem() {
        let item: NSStatusItem
        if let existing = statusItem {
            item = existing
        } else {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.title = ""
            if let icon = NSImage(named: "status-bar-icon") ?? NSImage(contentsOfFile: Bundle.main.path(forResource: "status-bar-icon", ofType: "png") ?? "") {
                icon.isTemplate = true
                item.button?.image = icon
            } else {
                item.button?.title = "⌥⇥"
            }
            item.button?.toolTip = "Option+Tab window switcher. Cross-Space discovery uses Screen Recording permission for whitelisted apps."
            statusItem = item
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Option-tab is running", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(screenRecordingStatusItem())
        if !permissionsMonitor.isScreenRecordingGranted {
            menu.addItem(NSMenuItem(title: "Request Screen Recording", action: #selector(requestScreenRecording), keyEquivalent: ""))
        }
        menu.addItem(NSMenuItem(title: "Open Screen Recording Settings", action: #selector(openScreenRecordingSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(crossSpaceTargetsMenuItem())
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Open Accessibility Settings", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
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

    private func openSystemSettings(anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Hotkey and Event Monitoring

    private func wireHotKeyService() {
        hotKeyService.onHotKeyPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.handleOptionTab()
            }
        }
        hotKeyService.onShiftHotKeyPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.handleOptionShiftTab()
            }
        }
    }

    private func wireEventMonitorService() {
        eventMonitorService.onOptionReleased = { [weak self] in
            DispatchQueue.main.async {
                self?.handleOptionReleased()
            }
        }
        eventMonitorService.onTabPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.advanceSelection()
            }
        }
        eventMonitorService.onShiftTabPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.retreatSelection()
            }
        }
        eventMonitorService.onDownArrowPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.advanceSelection()
            }
        }
        eventMonitorService.onUpArrowPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.retreatSelection()
            }
        }
        eventMonitorService.onLeftArrowPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.retreatSelection()
            }
        }
        eventMonitorService.onRightArrowPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.advanceSelection()
            }
        }
        eventMonitorService.onEscapePressed = { [weak self] in
            DispatchQueue.main.async {
                self?.cancelSelection()
            }
        }
        eventMonitorService.onClickOutsideOverlay = { [weak self] in
            DispatchQueue.main.async {
                self?.cancelSelection()
            }
        }
    }

    private func startHotKeyIfPossible(showWarning: Bool) {
        guard !hotKeyRegistered else {
            writeRuntimeDiagnostics(includeWindowReport: false)
            return
        }

        hotKeyRegistered = hotKeyService.register()
        writeRuntimeDiagnostics(includeWindowReport: false)

        if hotKeyRegistered {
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
            self?.startHotKeyIfPossible(showWarning: false)
        }
        timer.tolerance = 0.3
        permissionRetryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func wireOptionKeyMonitor() {
        optionKeyMonitor.onOptionPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.handleOptionPressed()
            }
        }
    }

    private func handleOptionPressed() {
        // Pre-warm window discovery as soon as Option is held, so that the overlay
        // can appear instantly when Tab is pressed. Avoid redundant work if a session
        // is already active or being prepared.
        guard activeSession == nil, !isPreparingSession else { return }
        startPreparingSession()
    }

    private func handleOptionTab() {
        if activeSession != nil {
            advanceSelection()
            return
        }

        if isPreparingSession {
            // Ignore Tab presses while the overlay is still being prepared. This
            // prevents the selection from jumping to the middle when the user
            // holds Option and taps Tab repeatedly before the overlay appears.
            return
        }

        startPreparingSession()
    }

    private func handleOptionShiftTab() {
        if activeSession != nil {
            retreatSelection()
            return
        }

        if isPreparingSession {
            queuedSelectionOffset -= 1
            lastDecision = "queuedRetreatWhilePreparing:\(queuedSelectionOffset)"
            return
        }

        // Start a session and then select the last item.
        startPreparingSession()
        queuedSelectionOffset = -1
    }

    private func handleOptionReleased() {
        if activeSession != nil {
            finishSelection()
            return
        }

        if isPreparingSession {
            finishWhenPrepared = true
            lastDecision = "finishQueuedWhilePreparing"
        }
    }

    // MARK: - Session Lifecycle

    private func startPreparingSession() {
        isPreparingSession = true
        queuedSelectionOffset = 0
        finishWhenPrepared = false
        cancelWhenPrepared = false
        preparationGeneration += 1
        preparationStartTime = Date()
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
        eventMonitorService.overlayPanel = overlay.currentPanel
        eventMonitorService.start()
        lastDecision = "shown:\(session.items.count)"

        // If the user released Option while enumeration was still running, finish
        // immediately so a single Option+Tab press reliably switches windows.
        let optionReleasedDuringPreparation = optionKeyMonitor.consumeReleaseAfter(self.preparationStartTime ?? Date.distantPast)
        let shouldFinish = finishWhenPrepared || optionReleasedDuringPreparation
        clearPreparationState()
        if shouldFinish {
            finishSelection()
        }
    }

    private func clearPreparationState() {
        queuedSelectionOffset = 0
        finishWhenPrepared = false
        cancelWhenPrepared = false
        preparationStartTime = nil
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

        eventMonitorService.stop()
        overlay.hideImmediate(relinquishingKey: true)
        activeSession = nil
        runtimeItemsByWindowID.removeAll()
        windowRaiser.raise(runtimeItem)
    }

    private func cancelSelection() {
        eventMonitorService.stop()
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
            eventTapAvailable: hotKeyRegistered,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "unknown",
            bundlePath: Bundle.main.bundlePath,
            visibleWindowCount: -1,
            eventTapStarted: hotKeyRegistered,
            lastKeyEvent: "none",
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
        alert.messageText = "Option-tab needs Accessibility permission"
        alert.informativeText = "Open System Settings > Privacy & Security > Accessibility and grant permission to this app. Screen Recording is optional and unlocks cross-Space window discovery."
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
        if accessibilityGranted {
            startHotKeyIfPossible(showWarning: false)
        }
    }

    func permissionsMonitorScreenRecordingChanged(_ monitor: PermissionsMonitor) {
        installStatusItem()
    }
}
