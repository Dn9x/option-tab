public struct WindowSnapshot: Equatable, Identifiable {
    public let id: Int
    public let title: String

    public init(id: Int, title: String) {
        self.id = id
        self.title = title
    }
}

public struct AppWindowGroup: Equatable {
    public let bundleIdentifier: String
    public let appName: String
    public let windows: [WindowSnapshot]

    public init(bundleIdentifier: String, appName: String, windows: [WindowSnapshot]) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.windows = windows
    }
}

public struct VisibleWindowItem: Equatable, Identifiable {
    public var id: Int { window.id }

    public let app: AppWindowGroup
    public let window: WindowSnapshot
}

public struct WindowSwitchingSession: Equatable {
    public let items: [VisibleWindowItem]
    public let selectedIndex: Int

    public var selected: VisibleWindowItem? {
        guard !items.isEmpty else { return nil }
        return items[selectedIndex]
    }

    public func advance() -> WindowSwitchingSession {
        guard !items.isEmpty else { return self }
        return WindowSwitchingSession(
            items: items,
            selectedIndex: (selectedIndex + 1) % items.count
        )
    }

    public func retreat() -> WindowSwitchingSession {
        guard !items.isEmpty else { return self }
        return WindowSwitchingSession(
            items: items,
            selectedIndex: (selectedIndex - 1 + items.count) % items.count
        )
    }
}

public struct WindowSwitchingModel {
    public init() {}

    public func visibleItems(
        from groups: [AppWindowGroup],
        targetBundleIdentifiers: Set<String> = []
    ) -> [VisibleWindowItem] {
        groups.flatMap { group in
            // The switcher is only useful for apps with more than one window.
            // Whitelisted cross-Space targets are scanned more aggressively, but a
            // single-window target should still be hidden like any other app.
            guard group.windows.count > 1 else { return [VisibleWindowItem]() }
            return group.windows.map { window in
                VisibleWindowItem(app: group, window: window)
            }
        }
    }

    public func startSession(
        with groups: [AppWindowGroup],
        targetBundleIdentifiers: Set<String> = []
    ) -> WindowSwitchingSession {
        WindowSwitchingSession(items: visibleItems(from: groups, targetBundleIdentifiers: targetBundleIdentifiers), selectedIndex: 0)
    }
}
