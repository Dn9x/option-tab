import AppKit
import ApplicationServices
import CoreGraphics
import OptionTabCore

/// A runtime representation of a single window, carrying both the lightweight snapshot
/// shown in the overlay and the identifiers needed to focus it.
struct RuntimeWindowItem {
    let snapshot: WindowSnapshot
    let appName: String
    let bundleIdentifier: String
    let processIdentifier: pid_t
    let icon: NSImage?
    let cgWindowID: CGWindowID?
    let isMinimized: Bool
    let focusTarget: RuntimeFocusTarget
}

/// The focus strategy for a `RuntimeWindowItem`.
enum RuntimeFocusTarget {
    /// Both an AX element and a `CGWindowID` are available — use the hybrid SLPS + AX path.
    case hybrid(axElement: AXUIElement, cgWindowID: CGWindowID)
    /// Only a `CGWindowID` is available — best-effort SLPS-only raise.
    case cgOnly(cgWindowID: CGWindowID)
    /// Only an AX element is available — current-Space AX raise.
    case axOnly(axElement: AXUIElement)
}

/// A runtime representation of an application's window group.
struct RuntimeWindowGroup {
    let snapshot: AppWindowGroup
    let windows: [RuntimeWindowItem]
}
