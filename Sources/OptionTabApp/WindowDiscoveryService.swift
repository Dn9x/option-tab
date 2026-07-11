import AppKit
import ApplicationServices
import CoreGraphics
import OptionTabCore

private let windowDiscoveryTraceQueue = DispatchQueue(label: "local.option-tab.window-discovery-trace")

/// Discovers windows for the switcher, using a cross-Space CG + AX brute-force path
/// only for whitelisted applications and falling back to lightweight AX enumeration
/// for everything else.
final class WindowDiscoveryService {

    // MARK: - Budgets and Timeouts

    private static let messagingTimeout: Float = 0.2
    private static let runtimeGroupTimeout: TimeInterval = 1.5
    private static let slowAppCooldown: TimeInterval = 8
    private static let bruteForcePerMissingWindowLimit = 10000
    private static let bruteForcePerAppTimeBudget: TimeInterval = 1.0
    private static let bruteForceCacheTTL: TimeInterval = 15.0
    private static let overallDiscoveryTimeout: TimeInterval = 2.5

    // MARK: - State

    private let inclusionPolicy = WindowInclusionPolicy()
    private let discoveryQueue = DispatchQueue(
        label: "local.option-tab.window-discovery",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let stateQueue = DispatchQueue(label: "local.option-tab.discovery-state")
    private var slowAppSkipUntil: [pid_t: Date] = [:]
    private var nextWindowID = 1

    private struct BruteForceCacheEntry {
        let timestamp: Date
        let box: AXElementBox
    }
    private var bruteForceCache: [pid_t: [CGWindowID: BruteForceCacheEntry]] = [:]

    // MARK: - Public API

    /// Returns runtime window groups for whitelisted applications only.
    ///
    /// - Parameters:
    ///   - targetBundleIdentifiers: Bundle IDs that should be scanned.
    ///   - screenRecordingGranted: Whether Screen Recording is authorized; without it
    ///     the cross-Space path is skipped and only current-Space windows are found.
    func windowGroups(
        targetBundleIdentifiers: Set<String>,
        screenRecordingGranted: Bool
    ) -> [RuntimeWindowGroup] {
        let apps = NSWorkspace.shared.runningApplications
            .filter { app in
                guard let bundleIdentifier = app.bundleIdentifier else { return false }
                return app.activationPolicy == .regular
                    && !app.isTerminated
                    && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
                    && targetBundleIdentifiers.contains(bundleIdentifier)
            }

        recordTrace("windowGroups start apps=\(apps.count) screenRecording=\(screenRecordingGranted)")

        // Enumerate apps concurrently with bounded parallelism and a hard overall
        // timeout. This prevents a handful of slow apps from blocking the overlay.
        let resultsQueue = DispatchQueue(label: "local.option-tab.window-results")
        var results: [RuntimeWindowGroup?] = Array(repeating: nil, count: apps.count)

        let operationQueue = OperationQueue()
        operationQueue.name = "local.option-tab.discovery-per-app"
        operationQueue.qualityOfService = .userInteractive
        operationQueue.maxConcurrentOperationCount = 6

        let completionGroup = DispatchGroup()

        for (index, app) in apps.enumerated() {
            let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
            if shouldSkipSlowApp(processIdentifier: app.processIdentifier) {
                recordTrace("runtimeGroup skipSlowApp app=\(appName) pid=\(app.processIdentifier)")
                continue
            }

            completionGroup.enter()
            let operation = BlockOperation { [weak self] in
                defer { completionGroup.leave() }
                guard let self else { return }
                self.recordTrace("runtimeGroup start app=\(appName) pid=\(app.processIdentifier)")
                let started = CFAbsoluteTimeGetCurrent()
                let result = self.timedRuntimeGroup(
                    for: app,
                    targetBundleIdentifiers: targetBundleIdentifiers,
                    screenRecordingGranted: screenRecordingGranted
                )
                let durationMs = Int((CFAbsoluteTimeGetCurrent() - started) * 1000)
                self.recordTrace("runtimeGroup end app=\(appName) pid=\(app.processIdentifier) durationMs=\(durationMs) windows=\(result?.windows.count ?? 0)")
                resultsQueue.sync {
                    results[index] = result
                }
            }
            operationQueue.addOperation(operation)
        }

        let overallWait = completionGroup.wait(timeout: .now() + Self.overallDiscoveryTimeout)
        if overallWait == .timedOut {
            recordTrace("windowGroups overall timeout after \(Self.overallDiscoveryTimeout)s")
        }

        let groups = results.compactMap { $0 }.sorted {
            $0.snapshot.appName.localizedCaseInsensitiveCompare($1.snapshot.appName) == .orderedAscending
        }

        recordTrace("windowGroups end groups=\(groups.count)")
        return groups
    }

    /// Returns a detailed textual report of the raw AX / CG / brute-force state for every app.
    ///
    /// This is intentionally verbose and is used only for `--debug-windows` diagnostics.
    func debugReport(
        targetBundleIdentifiers: Set<String>,
        screenRecordingGranted: Bool
    ) -> String {
        let apps = NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular
                    && !app.isTerminated
                    && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            }
            .sorted {
                ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending
            }

        var lines: [String] = []
        lines.append("Debug report: targetBundleIDs=\(targetBundleIdentifiers.sorted()) screenRecording=\(screenRecordingGranted)")

        for app in apps {
            let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
            let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
            let pid = app.processIdentifier
            let isTarget = targetBundleIdentifiers.contains(bundleIdentifier)
            lines.append("")
            lines.append("=== \(appName) [\(bundleIdentifier)] pid=\(pid) target=\(isTarget) ===")

            if isTarget && screenRecordingGranted {
                let appElement = AXUIElementCreateApplication(pid)
                configureMessagingTimeout(for: appElement)

                let axElements = directWindowElements(from: appElement)
                lines.append("AX standard windows: \(axElements.count)")
                for (index, element) in axElements.enumerated() {
                    let title = windowTitle(element, fallback: appName)
                    let subrole = stringAttribute(kAXSubroleAttribute, from: element) ?? "<nil>"
                    let cgID = axCGWindowID(of: element).map(String.init) ?? "<nil>"
                    let minimized = boolAttribute(kAXMinimizedAttribute, from: element) ?? false
                    lines.append("  ax[\(index)] title='\(title)' subrole=\(subrole) cgID=\(cgID) minimized=\(minimized)")
                }

                let realIDs = realCGWindowIDs(for: pid)
                let cgSnapshots = CGWindowSnapshotProvider.snapshots(for: pid)
                let activeSpaces = currentActiveSpaceIDs()
                lines.append("CG snapshots: \(cgSnapshots.count) realCGWindowIDs: \(realIDs.sorted()) activeSpaces: \(activeSpaces)")
                for (index, snapshot) in cgSnapshots.enumerated() {
                    let spaces = cgsSpaces(for: snapshot.windowID).map { String($0) }.joined(separator: ",")
                    lines.append("  cg[\(index)] windowID=\(snapshot.windowID) title='\(snapshot.title)' alpha=\(snapshot.alpha) bounds=\(snapshot.bounds) onscreen=\(snapshot.isOnscreen) spaces=[\(spaces)]")
                }

                if let group = runtimeGroup(
                    for: app,
                    targetBundleIdentifiers: targetBundleIdentifiers,
                    screenRecordingGranted: screenRecordingGranted
                ) {
                    lines.append("Final entries: \(group.windows.count)")
                    for item in group.windows {
                        let focus = String(describing: item.focusTarget)
                        lines.append("  -> id=\(item.snapshot.id) title='\(item.snapshot.title)' cgID=\(item.cgWindowID.map(String.init) ?? "<nil>") focus=\(focus) minimized=\(item.isMinimized)")
                    }
                } else {
                    lines.append("Final entries: 0")
                }
            } else {
                let appElement = AXUIElementCreateApplication(pid)
                configureMessagingTimeout(for: appElement)
                let axWindows = directWindowElements(from: appElement)
                lines.append("Lightweight AX windows: \(axWindows.count)")
                for (index, window) in axWindows.enumerated() {
                    let title = windowTitle(window, fallback: appName)
                    lines.append("  ax[\(index)] title='\(title)'")
                }

                if let group = lightweightRuntimeGroup(for: app) {
                    lines.append("Final entries: \(group.windows.count)")
                    for item in group.windows {
                        lines.append("  -> id=\(item.snapshot.id) title='\(item.snapshot.title)'")
                    }
                } else {
                    lines.append("Final entries: 0")
                }
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Per-App Discovery

    private func timedRuntimeGroup(
        for app: NSRunningApplication,
        targetBundleIdentifiers: Set<String>,
        screenRecordingGranted: Bool
    ) -> RuntimeWindowGroup? {
        let group = DispatchGroup()
        var result: RuntimeWindowGroup?
        group.enter()
        discoveryQueue.async { [self] in
            result = self.runtimeGroup(
                for: app,
                targetBundleIdentifiers: targetBundleIdentifiers,
                screenRecordingGranted: screenRecordingGranted
            )
            group.leave()
        }

        if group.wait(timeout: .now() + Self.runtimeGroupTimeout) == .success {
            clearSlowApp(processIdentifier: app.processIdentifier)
            return result
        }

        markSlowApp(processIdentifier: app.processIdentifier)
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        recordTrace("runtimeGroup timeout app=\(appName) pid=\(app.processIdentifier)")
        return nil
    }

    private func runtimeGroup(
        for app: NSRunningApplication,
        targetBundleIdentifiers: Set<String>,
        screenRecordingGranted: Bool
    ) -> RuntimeWindowGroup? {
        let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
        let isTarget = targetBundleIdentifiers.contains(bundleIdentifier)

        if isTarget && screenRecordingGranted {
            return crossSpaceRuntimeGroup(for: app)
        }
        return lightweightRuntimeGroup(for: app)
    }

    // MARK: - Cross-Space Path

    private func crossSpaceRuntimeGroup(for app: NSRunningApplication) -> RuntimeWindowGroup? {
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        configureMessagingTimeout(for: appElement)

        // 1. Standard AX enumeration on the active Space.
        let standardAXElements = directWindowElements(from: appElement)
        let realIDs = realCGWindowIDs(for: pid)

        var axEntries: [WindowEntry] = []
        var seenCGIDs = Set<CGWindowID>()

        for element in standardAXElements {
            guard let subrole = stringAttribute(kAXSubroleAttribute, from: element),
                  subrole == kAXStandardWindowSubrole else { continue }
            guard let cgID = axCGWindowID(of: element) else { continue }
            guard realIDs.contains(cgID), isAtLeastNormalLevel(cgID) else { continue }
            guard seenCGIDs.insert(cgID).inserted else { continue }
            axEntries.append(makeWindowEntry(
                element: element,
                app: app,
                cgID: cgID,
                source: .axStandard
            ))
        }

        // 2. Authoritative CG window set.
        let cgSnapshots = CGWindowSnapshotProvider.snapshots(for: pid)
        let axKnownCGIDs = Set(axEntries.compactMap(\.cgID))
        let missingCGIDs = cgSnapshots
            .map(\.windowID)
            .filter { !axKnownCGIDs.contains($0) }

        recordTrace("crossSpace axStandard=\(standardAXElements.count) cgSnapshots=\(cgSnapshots.count) missing=\(missingCGIDs.count) app=\(appName) pid=\(pid)")

        // 3. Targeted brute-force for missing windows, using a per-app budget.
        // The previous global budget let slow non-target apps starve target apps,
        // which is why Chrome/Finder sometimes only showed current-Space windows.
        // Long-running browsers assign AX element IDs well beyond the old 0..<100
        // range, so the scan limit has been raised and the search is performed in
        // a single pass across all missing window IDs.
        let perAppBudget = BruteForceBudget(
            maxAttempts: Self.bruteForcePerMissingWindowLimit,
            deadline: DispatchTime.now() + Self.bruteForcePerAppTimeBudget
        )

        var bruteEntries: [WindowEntry] = []
        var bruteSeenCGIDs = Set<CGWindowID>()
        var missingElementByCGID: [CGWindowID: AXUIElement] = [:]
        var uncachedMissingIDs: [CGWindowID] = []

        for missingID in missingCGIDs {
            if let box = cachedBruteForceBox(pid: pid, cgWindowID: missingID) {
                missingElementByCGID[missingID] = box.element
            } else {
                uncachedMissingIDs.append(missingID)
            }
        }

        if !uncachedMissingIDs.isEmpty {
            let foundElements = bruteForceElements(
                for: pid,
                targetCGIDs: Set(uncachedMissingIDs),
                realIDs: realIDs,
                budget: perAppBudget
            )
            for (cgID, element) in foundElements {
                missingElementByCGID[cgID] = element
                setCachedBruteForceBox(pid: pid, cgWindowID: cgID, box: AXElementBox(element: element))
            }
            recordTrace("crossSpace bruteForce found=\(foundElements.count)/\(uncachedMissingIDs.count) app=\(appName) pid=\(pid)")
        } else {
            recordTrace("crossSpace bruteForce cachedAll=\(missingCGIDs.count) app=\(appName) pid=\(pid)")
        }

        for (cgID, element) in missingElementByCGID {
            guard realIDs.contains(cgID),
                  isAtLeastNormalLevel(cgID),
                  bruteSeenCGIDs.insert(cgID).inserted else { continue }
            bruteEntries.append(makeWindowEntry(
                element: element,
                app: app,
                cgID: cgID,
                source: .axBrute
            ))
        }

        // 4. Combine AX entries and deduplicate by CGWindowID.
        let combinedAX = deduplicateAXEntries(axEntries + bruteEntries)
        let knownCGIDs = Set(combinedAX.compactMap(\.cgID))

        // 5. CG-only fallback for windows still missing an AX element.
        let activeSpaces = currentActiveSpaceIDs()
        let appIsHidden = app.isHidden
        var cgOnlyEntries: [WindowEntry] = []
        var filteredReasons: [CGWindowID: String] = [:]
        for snapshot in cgSnapshots where !knownCGIDs.contains(snapshot.windowID) {
            if isGhostWindow(snapshot, activeSpaceIDs: activeSpaces, appIsHidden: appIsHidden) {
                filteredReasons[snapshot.windowID] = "ghost"
                continue
            }
            // Active-Space windows should be visible to AX. If we only have a CG entry
            // on the active Space, it is almost always a phantom/preview and should be dropped.
            if isOnActiveSpace(snapshot.windowID, activeSpaceIDs: activeSpaces) {
                filteredReasons[snapshot.windowID] = "activeSpacePhantom"
                continue
            }
            // Windows whose Space list cannot be resolved are usually transient
            // overlays rather than real, focusable windows.
            let spaces = cgsSpaces(for: snapshot.windowID)
            guard !spaces.isEmpty else {
                filteredReasons[snapshot.windowID] = "noSpaces"
                continue
            }
            cgOnlyEntries.append(WindowEntry(
                element: nil,
                cgID: snapshot.windowID,
                title: snapshot.title,
                isMinimized: false,
                source: .cgOnly
            ))
        }

        let allEntries = combinedAX + cgOnlyEntries
        let filteredDesc = filteredReasons.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        recordTrace("crossSpace combined ax=\(axEntries.count) brute=\(bruteEntries.count) cgOnly=\(cgOnlyEntries.count) filtered=[\(filteredDesc)] final=\(allEntries.count) app=\(appName) pid=\(pid)")
        guard !allEntries.isEmpty else { return nil }

        let runtimeItems = allEntries.map { entry in
            makeRuntimeWindowItem(
                entry: entry,
                appName: appName,
                bundleIdentifier: bundleIdentifier,
                processIdentifier: pid,
                icon: app.icon
            )
        }

        return RuntimeWindowGroup(
            snapshot: AppWindowGroup(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                windows: runtimeItems.map(\.snapshot)
            ),
            windows: runtimeItems
        )
    }

    // MARK: - Lightweight AX Path

    private func lightweightRuntimeGroup(for app: NSRunningApplication) -> RuntimeWindowGroup? {
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        configureMessagingTimeout(for: appElement)

        // For non-target apps we only need current-Space windows. Use the same
        // direct AX enumeration the cross-space path uses instead of the heavy
        // AX tree traversal, which was timing out on many apps and starving
        // the global brute-force budget.
        let axWindows = directWindowElements(from: appElement)
        guard !axWindows.isEmpty else { return nil }

        let runtimeItems = axWindows.compactMap { axWindow -> RuntimeWindowItem? in
            guard isUsableWindow(axWindow) else { return nil }
            return makeRuntimeWindowItem(
                axWindow: axWindow,
                appName: appName,
                bundleIdentifier: bundleIdentifier,
                processIdentifier: pid,
                icon: app.icon
            )
        }

        guard !runtimeItems.isEmpty else { return nil }
        return RuntimeWindowGroup(
            snapshot: AppWindowGroup(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                windows: runtimeItems.map(\.snapshot)
            ),
            windows: runtimeItems
        )
    }

    // MARK: - Brute-Force Discovery

    private func bruteForceElements(
        for pid: pid_t,
        targetCGIDs: Set<CGWindowID>,
        realIDs: Set<CGWindowID>,
        budget: BruteForceBudget
    ) -> [CGWindowID: AXUIElement] {
        var token = Data(count: 20)
        var pidValue = pid
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: &pidValue) { Data($0) })
        var zero = Int32(0)
        token.replaceSubrange(4..<8, with: withUnsafeBytes(of: &zero) { Data($0) })
        var magic = Int32(0x636F_636F)
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: &magic) { Data($0) })

        let limit = UInt64(Self.bruteForcePerMissingWindowLimit)
        var remainingTargets = targetCGIDs
        var results: [CGWindowID: AXUIElement] = [:]

        for axId: AXUIElementID in 0..<limit {
            guard !remainingTargets.isEmpty else { break }
            guard budget.consume() else { break }

            var idValue = axId
            var mutableToken = token
            mutableToken.replaceSubrange(12..<20, with: withUnsafeBytes(of: &idValue) { Data($0) })
            guard let element = _AXUIElementCreateWithRemoteToken(mutableToken as CFData)?.takeRetainedValue() else {
                continue
            }
            guard let subrole = stringAttribute(kAXSubroleAttribute, from: element),
                  subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else {
                continue
            }
            guard let cgID = axCGWindowID(of: element),
                  remainingTargets.contains(cgID),
                  realIDs.contains(cgID),
                  isAtLeastNormalLevel(cgID) else {
                continue
            }
            results[cgID] = element
            remainingTargets.remove(cgID)
        }

        return results
    }

    // MARK: - Cache

    private func cachedBruteForceBox(pid: pid_t, cgWindowID: CGWindowID) -> AXElementBox? {
        stateQueue.sync {
            guard let entry = bruteForceCache[pid]?[cgWindowID],
                  Date().timeIntervalSince(entry.timestamp) < Self.bruteForceCacheTTL else {
                return nil
            }
            return entry.box
        }
    }

    private func setCachedBruteForceBox(pid: pid_t, cgWindowID: CGWindowID, box: AXElementBox) {
        stateQueue.sync {
            if bruteForceCache[pid] == nil {
                bruteForceCache[pid] = [:]
            }
            bruteForceCache[pid]?[cgWindowID] = BruteForceCacheEntry(timestamp: Date(), box: box)
        }
    }

    // MARK: - Entry Helpers

    private enum EntrySource {
        case axStandard
        case axBrute
        case cgOnly
    }

    private struct WindowEntry {
        let element: AXUIElement?
        let cgID: CGWindowID?
        let title: String
        let isMinimized: Bool
        let source: EntrySource
    }

    private func makeWindowEntry(
        element: AXUIElement,
        app: NSRunningApplication,
        cgID: CGWindowID?,
        source: EntrySource
    ) -> WindowEntry {
        let title = windowTitle(element, fallback: app.localizedName ?? app.bundleIdentifier ?? "Untitled")
        let isMinimized = boolAttribute(kAXMinimizedAttribute, from: element) ?? false
        return WindowEntry(
            element: element,
            cgID: cgID,
            title: title,
            isMinimized: isMinimized,
            source: source
        )
    }

    private func deduplicateAXEntries(_ entries: [WindowEntry]) -> [WindowEntry] {
        var seenCGIDs = Set<CGWindowID>()
        var seenElements = Set<Int>()
        return entries.filter { entry in
            if let cgID = entry.cgID {
                guard seenCGIDs.insert(cgID).inserted else { return false }
                return true
            }
            if let element = entry.element {
                let key = Int(CFHash(element))
                guard seenElements.insert(key).inserted else { return false }
                return true
            }
            return true
        }
    }

    private func makeRuntimeWindowItem(
        entry: WindowEntry,
        appName: String,
        bundleIdentifier: String,
        processIdentifier: pid_t,
        icon: NSImage?
    ) -> RuntimeWindowItem {
        let id: Int
        if let cgID = entry.cgID {
            id = Int(cgID)
        } else {
            id = nextWindowIDValue()
        }
        let snapshot = WindowSnapshot(id: id, title: entry.title)

        // Standard AX elements are current-Space windows: AX-only raise is the most reliable path.
        // Brute-force AX elements are cross-Space windows: use the hybrid SLPS + AX path.
        // CG-only entries have no AX element: best-effort SLPS-only fallback.
        let focusTarget: RuntimeFocusTarget
        switch entry.source {
        case .axStandard:
            focusTarget = .axOnly(axElement: entry.element!)
        case .axBrute:
            focusTarget = .hybrid(axElement: entry.element!, cgWindowID: entry.cgID!)
        case .cgOnly:
            focusTarget = .cgOnly(cgWindowID: entry.cgID!)
        }

        return RuntimeWindowItem(
            snapshot: snapshot,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            processIdentifier: processIdentifier,
            icon: icon,
            cgWindowID: entry.cgID,
            isMinimized: entry.isMinimized,
            focusTarget: focusTarget
        )
    }

    private func makeRuntimeWindowItem(
        axWindow: AXUIElement,
        appName: String,
        bundleIdentifier: String,
        processIdentifier: pid_t,
        icon: NSImage?
    ) -> RuntimeWindowItem {
        let title = windowTitle(axWindow, fallback: appName)
        let id = nextWindowIDValue()
        let snapshot = WindowSnapshot(id: id, title: title)
        return RuntimeWindowItem(
            snapshot: snapshot,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            processIdentifier: processIdentifier,
            icon: icon,
            cgWindowID: nil,
            isMinimized: boolAttribute(kAXMinimizedAttribute, from: axWindow) ?? false,
            focusTarget: .axOnly(axElement: axWindow)
        )
    }

    // MARK: - Ghost Filter

    private func isGhostWindow(_ snapshot: CGWindowSnapshot, activeSpaceIDs: Set<Int>, appIsHidden: Bool) -> Bool {
        guard !snapshot.isOnscreen else { return false }
        if appIsHidden { return false }
        let windowSpaces = Set(cgsSpaces(for: snapshot.windowID).map { Int($0) })
        guard !windowSpaces.isEmpty else { return false }
        return !windowSpaces.isDisjoint(with: activeSpaceIDs)
    }

    private func isOnActiveSpace(_ windowID: CGWindowID, activeSpaceIDs: Set<Int>) -> Bool {
        let windowSpaces = Set(cgsSpaces(for: windowID).map { Int($0) })
        guard !windowSpaces.isEmpty else { return false }
        return !windowSpaces.isDisjoint(with: activeSpaceIDs)
    }

    // MARK: - AX Helpers

    private func directWindowElements(from appElement: AXUIElement) -> [AXUIElement] {
        let windows = elementArrayAttribute(kAXWindowsAttribute, from: appElement)
        let minimizedWindows = elementArrayAttribute("AXMinimizedWindows", from: appElement)
        var seen = Set<Int>()
        return (windows + minimizedWindows).filter { element in
            let key = Int(CFHash(element))
            guard seen.insert(key).inserted else { return false }
            return isUsableWindow(element)
        }
    }

    private func isUsableWindow(_ window: AXUIElement) -> Bool {
        let role: WindowRole?
        var roleValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &roleValue) == .success,
           let rawRole = roleValue as? String {
            role = WindowRole(axRole: rawRole)
        } else {
            role = nil
        }

        let isMinimized: Bool
        var minimizedValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success,
           let minimized = minimizedValue as? Bool {
            isMinimized = minimized
        } else {
            isMinimized = false
        }

        return inclusionPolicy.includes(role: role, isMinimized: isMinimized)
    }

    private func windowTitle(_ window: AXUIElement, fallback: String) -> String {
        if let title = stringAttribute(kAXTitleAttribute, from: window),
           !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        return fallback
    }

    private func elementArrayAttribute(_ attribute: String, from element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return []
        }
        let elements = extractAccessibilityElements(from: value)
        elements.forEach(configureMessagingTimeout)
        return elements
    }

    private func stringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func boolAttribute(_ attribute: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? Bool
    }

    private func configureMessagingTimeout(for element: AXUIElement) {
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
    }

    // MARK: - ID Generation

    private func nextWindowIDValue() -> Int {
        stateQueue.sync {
            let id = nextWindowID
            nextWindowID += 1
            return id
        }
    }

    // MARK: - Slow App Cooldown

    private func shouldSkipSlowApp(processIdentifier: pid_t) -> Bool {
        stateQueue.sync {
            guard let skipUntil = slowAppSkipUntil[processIdentifier] else { return false }
            if skipUntil <= Date() {
                slowAppSkipUntil.removeValue(forKey: processIdentifier)
                return false
            }
            return true
        }
    }

    private func markSlowApp(processIdentifier: pid_t) {
        stateQueue.sync {
            slowAppSkipUntil[processIdentifier] = Date().addingTimeInterval(Self.slowAppCooldown)
        }
    }

    private func clearSlowApp(processIdentifier: pid_t) {
        _ = stateQueue.sync {
            slowAppSkipUntil.removeValue(forKey: processIdentifier)
        }
    }

    // MARK: - Tracing

    private func recordTrace(_ line: String) {
        windowDiscoveryTraceQueue.async {
            let url = URL(fileURLWithPath: "/tmp/option-tab-window-discovery-trace.log")
            let text = "\(Date()) \(line)\n"
            guard let data = text.data(using: .utf8) else { return }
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
}

// MARK: - Brute-Force Budget

private final class BruteForceBudget {
    private let stateQueue = DispatchQueue(label: "local.option-tab.brute-force-budget")
    private var remainingAttempts: Int
    private let deadline: DispatchTime

    init(maxAttempts: Int, deadline: DispatchTime) {
        self.remainingAttempts = maxAttempts
        self.deadline = deadline
    }

    @discardableResult
    func consume() -> Bool {
        stateQueue.sync {
            if remainingAttempts <= 0 || DispatchTime.now() >= deadline {
                return false
            }
            remainingAttempts -= 1
            return true
        }
    }

    var hasCapacity: Bool {
        stateQueue.sync {
            remainingAttempts > 0 && DispatchTime.now() < deadline
        }
    }
}

// MARK: - Shared AX Helpers

func extractAccessibilityElements(from value: CFTypeRef?) -> [AXUIElement] {
    guard let value else { return [] }

    if CFGetTypeID(value) == AXUIElementGetTypeID() {
        return [unsafeBitCast(value, to: AXUIElement.self)]
    }

    guard let array = value as? [AnyObject] else {
        return []
    }

    return array.compactMap { item in
        guard CFGetTypeID(item) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(item, to: AXUIElement.self)
    }
}

private extension WindowRole {
    init(axRole: String) {
        switch axRole {
        case kAXWindowRole:
            self = .window
        case kAXSheetRole:
            self = .sheet
        case "AXDialog":
            self = .dialog
        default:
            self = .unknown(axRole)
        }
    }
}

