import AppKit
import ApplicationServices
import OptionTabCore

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
    private var nextWindowID = 1
    private let inclusionPolicy = WindowInclusionPolicy()

    func windowGroups() -> [RuntimeWindowGroup] {
        NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular
                    && !app.isTerminated
                    && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            }
            .compactMap(runtimeGroup)
            .sorted { $0.snapshot.appName.localizedCaseInsensitiveCompare($1.snapshot.appName) == .orderedAscending }
    }

    func focus(_ item: RuntimeWindowItem) {
        switch item.focusTarget {
        case let .accessibility(axWindow):
            focusAccessibilityWindow(axWindow, processIdentifier: item.processIdentifier)
        }
    }

    private func focusAccessibilityWindow(_ axWindow: AXUIElement, processIdentifier: pid_t) {
        let appElement = AXUIElementCreateApplication(processIdentifier)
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
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
            let axWindows = value as? [AXUIElement] ?? []
            lines.append("- \(appName) [\(bundleIdentifier)] pid=\(app.processIdentifier) axResult=\(result.rawValue) axWindows=\(axWindows.count)")

            for (index, window) in axWindows.enumerated() {
                let role = stringAttribute(kAXRoleAttribute, from: window) ?? "nil"
                let title = stringAttribute(kAXTitleAttribute, from: window) ?? "nil"
                let minimized = boolAttribute(kAXMinimizedAttribute, from: window).map(String.init(describing:)) ?? "nil"
                let usable = isUsableWindow(window)
                lines.append("  ax[\(index)] role=\(role) minimized=\(minimized) usable=\(usable) title=\(title)")
            }

            let cgWindows = cgWindowTitles(for: app.processIdentifier)
            lines.append("  cgWindows=\(cgWindows.count)")
            for (index, title) in cgWindows.enumerated() {
                lines.append("  cg[\(index)] title=\(title)")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private func runtimeGroup(for app: NSRunningApplication) -> RuntimeWindowGroup? {
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        let bundleIdentifier = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?

        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement] else {
            return nil
        }

        let axRuntimeWindows = axWindows.compactMap { axWindow -> RuntimeWindowItem? in
            guard isUsableWindow(axWindow) else { return nil }
            let title = windowTitle(axWindow, fallback: appName)
            let id = nextWindowID
            nextWindowID += 1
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
