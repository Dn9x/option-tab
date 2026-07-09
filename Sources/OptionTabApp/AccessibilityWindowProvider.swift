import AppKit
import ApplicationServices
import OptionTabCore

private let windowProviderTraceQueue = DispatchQueue(label: "local.option-tab.window-provider-trace")

struct RuntimeWindowItem {
    let snapshot: WindowSnapshot
    let appName: String
    let bundleIdentifier: String
    let processIdentifier: pid_t
    let icon: NSImage?
    let focusTarget: RuntimeFocusTarget
}

enum RuntimeFocusTarget {
    case accessibility(AXUIElement)
}

struct RuntimeWindowGroup {
    let snapshot: AppWindowGroup
    let windows: [RuntimeWindowItem]
}

final class AccessibilityWindowProvider {
    private static let messagingTimeout: Float = 0.2
    private static let runtimeGroupTimeout: TimeInterval = 1.2
    private static let slowAppCooldown: TimeInterval = 8
    private static let preferredTraversalAttributes = [
        kAXWindowsAttribute as String,
        kAXChildrenAttribute as String,
        "AXChildrenInNavigationOrder",
        "AXVisibleChildren",
        kAXFocusedWindowAttribute as String,
        kAXMainWindowAttribute as String,
        "AXContents",
        "AXTabs",
        "AXSheets",
        "AXExtrasMenuBar",
        "AXMinimizedWindows"
    ]
    private var nextWindowID = 1
    private let inclusionPolicy = WindowInclusionPolicy()
    private let runtimeGroupQueue = DispatchQueue(label: "local.option-tab.runtime-group", qos: .userInitiated, attributes: .concurrent)
    private let stateQueue = DispatchQueue(label: "local.option-tab.window-provider-state")
    private var slowAppSkipUntil: [pid_t: Date] = [:]

    func windowGroups() -> [RuntimeWindowGroup] {
        let apps = NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular
                    && !app.isTerminated
                    && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            }
        recordWindowProviderTrace("windowGroups start apps=\(apps.count)")
        let groups = apps.compactMap { app -> RuntimeWindowGroup? in
            let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
            if shouldSkipSlowApp(processIdentifier: app.processIdentifier) {
                recordWindowProviderTrace("runtimeGroup skipSlowApp app=\(appName) pid=\(app.processIdentifier)")
                return nil
            }
            recordWindowProviderTrace("runtimeGroup start app=\(appName) pid=\(app.processIdentifier)")
            let started = CFAbsoluteTimeGetCurrent()
            let result = timedRuntimeGroup(for: app, timeout: Self.runtimeGroupTimeout)
            let durationMs = Int((CFAbsoluteTimeGetCurrent() - started) * 1000)
            recordWindowProviderTrace("runtimeGroup end app=\(appName) pid=\(app.processIdentifier) durationMs=\(durationMs) windows=\(result?.windows.count ?? 0)")
            return result
        }.sorted {
            $0.snapshot.appName.localizedCaseInsensitiveCompare($1.snapshot.appName) == .orderedAscending
        }
        recordWindowProviderTrace("windowGroups end groups=\(groups.count)")
        return groups
    }

    func focus(_ item: RuntimeWindowItem) {
        switch item.focusTarget {
        case let .accessibility(axWindow):
            focusAccessibilityWindow(axWindow, processIdentifier: item.processIdentifier)
        }
    }

    private func focusAccessibilityWindow(_ axWindow: AXUIElement, processIdentifier: pid_t) {
        let appElement = AXUIElementCreateApplication(processIdentifier)
        configureMessagingTimeout(for: appElement)
        configureMessagingTimeout(for: axWindow)
        AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, axWindow)
        AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)

        if let app = NSRunningApplication(processIdentifier: processIdentifier) {
            app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, axWindow)
        }
    }

    func debugReport() -> String {
        var lines = [String]()
        lines.append("runningApplications:")

        for app in NSWorkspace.shared.runningApplications
            .filter({ $0.activationPolicy == .regular && !$0.isTerminated })
            .sorted(by: { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }) {
            let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
            let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            configureMessagingTimeout(for: appElement)
            let axWindows = elementArrayAttribute(kAXWindowsAttribute, from: appElement)
            let deepWindows = collectWindowElements(from: appElement)
            lines.append("- \(appName) [\(bundleIdentifier)] pid=\(app.processIdentifier) axWindows=\(axWindows.count) deepAxWindows=\(deepWindows.count)")

            for (index, window) in axWindows.enumerated() {
                let role = stringAttribute(kAXRoleAttribute, from: window) ?? "nil"
                let title = stringAttribute(kAXTitleAttribute, from: window) ?? "nil"
                let minimized = boolAttribute(kAXMinimizedAttribute, from: window).map(String.init(describing:)) ?? "nil"
                let usable = isUsableWindow(window)
                lines.append("  ax[\(index)] role=\(role) minimized=\(minimized) usable=\(usable) title=\(title)")
            }

            for (index, window) in deepWindows.enumerated() {
                let role = stringAttribute(kAXRoleAttribute, from: window) ?? "nil"
                let title = stringAttribute(kAXTitleAttribute, from: window) ?? "nil"
                let minimized = boolAttribute(kAXMinimizedAttribute, from: window).map(String.init(describing:)) ?? "nil"
                let usable = isUsableWindow(window)
                lines.append("  deep[\(index)] role=\(role) minimized=\(minimized) usable=\(usable) title=\(title)")
            }

            let cgWindows = cgWindowTitles(for: app.processIdentifier)
            lines.append("  cgWindows=\(cgWindows.count)")
            for (index, title) in cgWindows.enumerated() {
                lines.append("  cg[\(index)] title=\(title)")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private func timedRuntimeGroup(for app: NSRunningApplication, timeout: TimeInterval) -> RuntimeWindowGroup? {
        let group = DispatchGroup()
        var result: RuntimeWindowGroup?
        group.enter()
        runtimeGroupQueue.async { [self] in
            result = runtimeGroup(for: app)
            group.leave()
        }

        if group.wait(timeout: .now() + timeout) == .success {
            clearSlowApp(processIdentifier: app.processIdentifier)
            return result
        }

        markSlowApp(processIdentifier: app.processIdentifier)
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        recordWindowProviderTrace("runtimeGroup timeout app=\(appName) pid=\(app.processIdentifier) timeoutMs=\(Int(timeout * 1000))")
        return nil
    }

    private func runtimeGroup(for app: NSRunningApplication) -> RuntimeWindowGroup? {
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        configureMessagingTimeout(for: appElement)
        let axWindows = directWindowElements(from: appElement)
        guard !axWindows.isEmpty else { return nil }

        let axRuntimeWindows = axWindows.compactMap { axWindow -> RuntimeWindowItem? in
            guard isUsableWindow(axWindow) else { return nil }
            let title = windowTitle(axWindow, fallback: appName)
            let id = nextWindowIDValue()
            let snapshot = WindowSnapshot(id: id, title: title)
            return RuntimeWindowItem(
                snapshot: snapshot,
                appName: appName,
                bundleIdentifier: bundleIdentifier,
                processIdentifier: app.processIdentifier,
                icon: app.icon,
                focusTarget: .accessibility(axWindow)
            )
        }

        let windows = axRuntimeWindows

        guard !windows.isEmpty else { return nil }

        return RuntimeWindowGroup(
            snapshot: AppWindowGroup(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                windows: windows.map(\.snapshot)
            ),
            windows: windows
        )
    }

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

    private func nextWindowIDValue() -> Int {
        stateQueue.sync {
            let id = nextWindowID
            nextWindowID += 1
            return id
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

    private func collectWindowElements(from appElement: AXUIElement) -> [AXUIElement] {
        let directWindows = elementArrayAttribute(kAXWindowsAttribute, from: appElement).filter(isUsableWindow)
        let traversal = AccessibilityElementTraversal(
            maxDepth: 12,
            maxVisitedCount: 4_096,
            elementKey: { element in
                Int(CFHash(element))
            },
            childElements: { [self] element in
                descendantElements(of: element)
            },
            isWindowElement: { [self] element in
                isUsableWindow(element)
            }
        )
        return traversal.collectWindows(root: appElement, seedElements: directWindows)
    }

    private func descendantElements(of element: AXUIElement) -> [AXUIElement] {
        let collector = AccessibilityAttributeElementCollector(
            attributeNames: { _ in
                Self.preferredTraversalAttributes
            },
            childElements: { [self] target, attribute in
                elementArrayAttribute(attribute, from: target)
            },
            elementKey: { target in
                Int(CFHash(target))
            }
        )
        return collector.collectChildren(from: element)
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

    private func cgWindowTitles(for processIdentifier: pid_t) -> [String] {
        guard let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        return windows.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0 else {
                return nil
            }
            return window[kCGWindowName as String] as? String ?? ""
        }
    }

    private func configureMessagingTimeout(for element: AXUIElement) {
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
    }

    private func shouldSkipSlowApp(processIdentifier: pid_t) -> Bool {
        stateQueue.sync {
            guard let skipUntil = slowAppSkipUntil[processIdentifier] else {
                return false
            }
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
}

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

private func recordWindowProviderTrace(_ line: String) {
    windowProviderTraceQueue.async {
        let url = URL(fileURLWithPath: "/tmp/option-tab-window-provider-trace.log")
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

struct AccessibilityElementTraversal<Element> {
    let maxDepth: Int
    let maxVisitedCount: Int
    let elementKey: (Element) -> Int
    let childElements: (Element) -> [Element]
    let isWindowElement: (Element) -> Bool

    func collectWindows(root: Element, seedElements: [Element]) -> [Element] {
        var windows = [Element]()
        var seenWindowKeys = Set<Int>()

        func appendWindow(_ element: Element) {
            let key = elementKey(element)
            if seenWindowKeys.insert(key).inserted {
                windows.append(element)
            }
        }

        seedElements.forEach(appendWindow)

        var queue = childElements(root).map {
            AccessibilityTraversalQueueItem(element: $0, depth: 1)
        }
        var cursor = 0
        var seenElementKeys: Set<Int> = [elementKey(root)]

        while cursor < queue.count, seenElementKeys.count < maxVisitedCount {
            let item = queue[cursor]
            cursor += 1

            let key = elementKey(item.element)
            if !seenElementKeys.insert(key).inserted {
                continue
            }

            if isWindowElement(item.element) {
                appendWindow(item.element)
            }

            guard item.depth < maxDepth else {
                continue
            }

            for child in childElements(item.element) {
                queue.append(AccessibilityTraversalQueueItem(element: child, depth: item.depth + 1))
            }
        }

        return windows
    }
}

private struct AccessibilityTraversalQueueItem<Element> {
    let element: Element
    let depth: Int
}

struct AccessibilityAttributeElementCollector<Element, Attribute: Hashable> {
    let attributeNames: (Element) -> [Attribute]
    let childElements: (Element, Attribute) -> [Element]
    let elementKey: (Element) -> Int

    func collectChildren(from element: Element) -> [Element] {
        var children = [Element]()
        var seen = Set<Int>()

        for attribute in attributeNames(element) {
            for child in childElements(element, attribute) {
                let key = elementKey(child)
                if seen.insert(key).inserted {
                    children.append(child)
                }
            }
        }

        return children
    }
}
