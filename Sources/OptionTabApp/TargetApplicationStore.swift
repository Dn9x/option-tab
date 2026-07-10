import AppKit
import Foundation

/// Holds the set of applications that should receive the cross-Space discovery path.
///
/// The default list covers the apps users most commonly multi-window. Changes are
/// in-memory for this iteration; persistence is deferred.
final class TargetApplicationStore {
    static let sharedDefaultBundleIDs: [String] = [
        "com.google.Chrome",
        "com.apple.Safari",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "com.apple.finder",
        "com.apple.Terminal",
        "dev.warp.Warp-Stable",
        "com.googlecode.iTerm2"
    ]

    private var targets: Set<String>

    init(defaults: [String] = TargetApplicationStore.sharedDefaultBundleIDs) {
        self.targets = Set(defaults)
    }

    /// Returns `true` if `bundleIdentifier` is in the cross-Space target list.
    func isTarget(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return targets.contains(bundleIdentifier)
    }

    /// Adds a bundle identifier to the target list.
    func addTarget(_ bundleIdentifier: String) {
        targets.insert(bundleIdentifier)
    }

    /// Removes a bundle identifier from the target list.
    func removeTarget(_ bundleIdentifier: String) {
        targets.remove(bundleIdentifier)
    }

    /// Returns the current target bundle identifiers, sorted alphabetically.
    func currentTargets() -> [String] {
        targets.sorted()
    }
}
