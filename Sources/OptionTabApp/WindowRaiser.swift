import AppKit
import ApplicationServices
import Foundation

/// Raises a `RuntimeWindowItem` across three paths.
///
/// - **AX-only**: window is on the active Space and has no `CGWindowID`.
/// - **Hybrid (SLPS + AX)**: both an AX element and a `CGWindowID` are available.
/// - **SLPS-only fallback**: only a `CGWindowID` is available.
struct WindowRaiser {

    /// Background queue for SkyLight + AX raise calls.
    private static let raiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "local.option-tab.raise"
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    /// Raises the specified window and brings its application to the foreground.
    func raise(_ item: RuntimeWindowItem) {
        guard let app = NSRunningApplication(processIdentifier: item.processIdentifier) else {
            return
        }

        // Deminimize first if we have an AX element.
        switch item.focusTarget {
        case let .hybrid(element, _), let .axOnly(element):
            if item.isMinimized {
                deminimize(element: element, title: item.snapshot.title)
            }
        case .cgOnly:
            break
        }

        switch item.focusTarget {
        case let .axOnly(element):
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            app.activate()

        case let .hybrid(element, cgWindowID):
            let box = AXElementBox(element: element)
            let pid = item.processIdentifier
            Self.raiseQueue.addOperation {
                Self.performHybridRaise(elementBox: box, cgWindowID: cgWindowID, pid: pid)
            }

        case let .cgOnly(cgWindowID):
            let pid = item.processIdentifier
            Self.raiseQueue.addOperation {
                Self.performSLPSOnlyRaise(cgWindowID: cgWindowID, pid: pid)
            }
        }
    }

    // MARK: - Hybrid Path

    private static func performHybridRaise(elementBox: AXElementBox, cgWindowID: CGWindowID, pid: pid_t) {
        var psn = ProcessSerialNumber()
        let psnResult = _GetProcessForPID(pid, &psn)
        guard psnResult == noErr else { return }

        let frontResult = _SLPSSetFrontProcessWithOptions(
            &psn,
            cgWindowID,
            SLPSMode.userGenerated.rawValue
        )
        if frontResult != .success {
            // Best-effort: log only in debug builds.
            #if DEBUG
            print("[Raise] _SLPSSetFrontProcessWithOptions failed cgID \(cgWindowID): \(frontResult)")
            #endif
        }

        postMakeKeyWindowEvents(psn: &psn, cgWindowID: cgWindowID)
        _ = AXUIElementPerformAction(elementBox.element, kAXRaiseAction as CFString)
    }

    // MARK: - SLPS-Only Fallback

    private static func performSLPSOnlyRaise(cgWindowID: CGWindowID, pid: pid_t) {
        var psn = ProcessSerialNumber()
        let psnResult = _GetProcessForPID(pid, &psn)
        guard psnResult == noErr else { return }
        _SLPSSetFrontProcessWithOptions(
            &psn,
            cgWindowID,
            SLPSMode.userGenerated.rawValue
        )
        postMakeKeyWindowEvents(psn: &psn, cgWindowID: cgWindowID)
    }

    // MARK: - Make-Key Event Payload

    private static func postMakeKeyWindowEvents(psn: UnsafeMutablePointer<ProcessSerialNumber>, cgWindowID: CGWindowID) {
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        var localID = cgWindowID
        memcpy(&bytes[0x3c], &localID, MemoryLayout<CGWindowID>.size)
        memset(&bytes[0x20], 0xff, 0x10)

        bytes[0x08] = 0x01
        SLPSPostEventRecordTo(psn, &bytes)
        bytes[0x08] = 0x02
        SLPSPostEventRecordTo(psn, &bytes)
    }

    // MARK: - AX Helpers

    private func deminimize(element: AXUIElement, title: String) {
        let result = AXUIElementSetAttributeValue(
            element,
            kAXMinimizedAttribute as CFString,
            false as CFBoolean
        )
        #if DEBUG
        if result != .success {
            print("[Raise] failed to deminimize '\(title)': \(result.rawValue)")
        }
        #endif
    }
}
