import CoreGraphics
import Foundation

// MARK: - CGWindowSnapshot

/// A lightweight, value-typed view of a single window record returned by `CGWindowListCopyWindowInfo`.
struct CGWindowSnapshot: Sendable {
    /// The unique window identifier assigned by the window server.
    let windowID: CGWindowID

    /// The window title as reported by Core Graphics, or `"Untitled"` when missing or empty.
    let title: String

    /// The window bounds in screen coordinates.
    let bounds: CGRect

    /// The opacity of the window, ranging from `0.0` (invisible) to `1.0` (fully opaque).
    let alpha: Double

    /// The owning process identifier.
    let ownerPID: pid_t

    /// Whether `kCGWindowIsOnscreen` reports the window as currently visible.
    let isOnscreen: Bool
}

// MARK: - CGWindowSnapshotProvider

/// Enumerates window snapshots from Core Graphics for a single process.
enum CGWindowSnapshotProvider {

    /// Returns the standard windows owned by `pid`, including those on other Spaces.
    ///
    /// Filters applied:
    /// - `kCGWindowOwnerPID == pid`
    /// - `kCGWindowAlpha > 0`
    /// - bounds at least 100×50
    ///
    /// The layer filter is intentionally **not** applied here; callers that need the
    /// authoritative top-level set should use `realCGWindowIDs(for:)`.
    nonisolated static func snapshots(for pid: pid_t) -> [CGWindowSnapshot] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var result: [CGWindowSnapshot] = []
        result.reserveCapacity(8)

        for entry in raw {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid else {
                continue
            }
            guard let windowID = entry[kCGWindowNumber as String] as? CGWindowID else {
                continue
            }
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0 else { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            guard bounds.width > 100, bounds.height > 50 else { continue }

            let rawTitle = entry[kCGWindowName as String] as? String ?? ""
            let title = rawTitle.isEmpty ? "Untitled" : rawTitle
            let isOnscreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false

            result.append(CGWindowSnapshot(
                windowID: windowID,
                title: title,
                bounds: bounds,
                alpha: alpha,
                ownerPID: ownerPID,
                isOnscreen: isOnscreen
            ))
        }

        return result
    }
}

// MARK: - Spaces Helpers

/// Returns the set of Space IDs currently active across all displays.
nonisolated func currentActiveSpaceIDs() -> Set<Int> {
    guard let displays = CGSCopyManagedDisplaySpaces(CGS_CONNECTION) as? [[String: AnyObject]] else {
        return []
    }
    var result = Set<Int>()
    for display in displays {
        if let currentSpace = display["Current Space"] as? [String: AnyObject],
           let spaceID = (currentSpace["ManagedSpaceID"] as? NSNumber)?.intValue {
            result.insert(spaceID)
        }
    }
    return result
}

/// Returns the Space IDs hosting the given window.
nonisolated func cgsSpaces(for windowID: CGWindowID) -> [CGSSpaceID] {
    let array = [NSNumber(value: UInt32(windowID))] as CFArray
    guard let spaces = CGSCopySpacesForWindows(CGS_CONNECTION, kCGSAllSpacesMask, array) as? [NSNumber] else {
        return []
    }
    return spaces.map(\.uint64Value)
}

/// Returns the set of `CGWindowID`s that the window server reports as real top-level
/// windows of `pid` at layer 0.
nonisolated func realCGWindowIDs(for pid: pid_t) -> Set<CGWindowID> {
    let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
    guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: AnyObject]] else {
        return []
    }
    var ids = Set<CGWindowID>()
    for entry in raw {
        guard let owner = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owner == pid else { continue }
        let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        guard layer == 0 else { continue }
        guard let wid = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
        ids.insert(CGWindowID(wid))
    }
    return ids
}

/// Returns `true` when the window's CG level is at least `kCGNormalWindowLevel`.
nonisolated func isAtLeastNormalLevel(_ windowID: CGWindowID) -> Bool {
    guard isCGSConnectionAvailable else { return true }
    var level: Int32 = 0
    _ = CGSGetWindowLevel(CGS_CONNECTION, UInt32(windowID), &level)
    let normalLevel = CGWindowLevelForKey(.normalWindow)
    return level >= Int32(normalLevel)
}
