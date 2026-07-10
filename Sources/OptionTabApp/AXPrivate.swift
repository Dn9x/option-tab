import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Private Accessibility SPI

/// Returns the `CGWindowID` associated with an AX window element.
@_silgen_name("_AXUIElementGetWindow")
private nonisolated func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Returns the `CGWindowID` for an AX window element, or `nil` when the SPI call fails.
nonisolated func axCGWindowID(of element: AXUIElement) -> CGWindowID? {
    var windowID: CGWindowID = 0
    let result = _AXUIElementGetWindow(element, &windowID)
    return result == .success ? windowID : nil
}

// MARK: - SkyLight / SLPS Private SPI

typealias CGSConnectionID = UInt32
typealias CGSSpaceID = UInt64
typealias CGSSpaceMask = UInt64
typealias AXUIElementID = UInt64

/// All-spaces mask passed to `CGSCopySpacesForWindows`.
nonisolated let kCGSAllSpacesMask: CGSSpaceMask = 0xFFFF_FFFF_FFFF_FFFF

/// Returns the calling process's main connection to the Window Server.
@_silgen_name("CGSMainConnectionID")
nonisolated func CGSMainConnectionID() -> CGSConnectionID

/// The shared SkyLight connection ID for this process.
///
/// Initialising this at module load registers the app as a Window-Server peer, which
/// several SLPS APIs require on macOS 14+.
nonisolated let CGS_CONNECTION: CGSConnectionID = CGSMainConnectionID()

/// Whether the SkyLight connection looks usable.
nonisolated var isCGSConnectionAvailable: Bool { CGS_CONNECTION != 0 }

/// Modes accepted by `_SLPSSetFrontProcessWithOptions`.
enum SLPSMode: UInt32 {
    case allWindows = 0x100
    case userGenerated = 0x200
    case noWindows = 0x400
}

/// Brings a window owned by `psn` to the front, performing the Space switch when needed.
@_silgen_name("_SLPSSetFrontProcessWithOptions")
@discardableResult
nonisolated func _SLPSSetFrontProcessWithOptions(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>,
    _ wid: CGWindowID,
    _ mode: SLPSMode.RawValue
) -> CGError

/// Posts an event record directly to the front process via SkyLight.
@_silgen_name("SLPSPostEventRecordTo")
@discardableResult
nonisolated func SLPSPostEventRecordTo(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>,
    _ bytes: UnsafeMutablePointer<UInt8>
) -> CGError

/// Resolves a `ProcessSerialNumber` from a Unix `pid_t`.
@_silgen_name("GetProcessForPID")
@discardableResult
nonisolated func _GetProcessForPID(_ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

// MARK: - Cross-Space Discovery SPI

/// Creates an `AXUIElement` from a 20-byte remote token.
@_silgen_name("_AXUIElementCreateWithRemoteToken")
nonisolated func _AXUIElementCreateWithRemoteToken(_ token: CFData) -> Unmanaged<AXUIElement>?

/// Returns the Space IDs hosting the given window IDs.
@_silgen_name("CGSCopySpacesForWindows")
nonisolated func CGSCopySpacesForWindows(_ cid: CGSConnectionID, _ mask: CGSSpaceMask, _ windowIDs: CFArray) -> CFArray?

/// Returns the per-display managed Spaces dictionary.
@_silgen_name("CGSCopyManagedDisplaySpaces")
nonisolated func CGSCopyManagedDisplaySpaces(_ cid: CGSConnectionID) -> CFArray?

/// Reads the window-server level of a given window.
@_silgen_name("CGSGetWindowLevel")
@discardableResult
nonisolated func CGSGetWindowLevel(_ cid: CGSConnectionID, _ wid: UInt32, _ outLevel: UnsafeMutablePointer<Int32>) -> Int32

// MARK: - Sendable Bridges

/// Wraps an `AXUIElement` so it can cross actor/queue boundaries under strict concurrency.
struct AXElementBox: @unchecked Sendable {
    let element: AXUIElement
}
