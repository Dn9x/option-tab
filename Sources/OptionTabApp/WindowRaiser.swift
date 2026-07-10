import AppKit
import ApplicationServices
import Foundation

private let raiseTraceQueue = DispatchQueue(label: "local.option-tab.raise-trace")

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
            recordRaiseTrace("raise no app pid=\(item.processIdentifier) title='\(item.snapshot.title)'")
            return
        }

        recordRaiseTrace("raise start pid=\(item.processIdentifier) title='\(item.snapshot.title)' minimized=\(item.isMinimized) focus=\(item.focusTarget)")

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
            let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            app.activate()
            recordRaiseTrace("axOnly raise result=\(raised.rawValue)")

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
        // Ensure the SkyLight connection is initialized before any SLPS calls.
        _ = CGS_CONNECTION

        guard let app = NSRunningApplication(processIdentifier: pid) else {
            recordRaiseTrace("hybrid no app pid=\(pid) cgID=\(cgWindowID)")
            return
        }

        var psn = ProcessSerialNumber()
        let psnResult = _GetProcessForPID(pid, &psn)
        guard psnResult == noErr else {
            recordRaiseTrace("hybrid GetProcessForPID failed pid=\(pid) err=\(psnResult)")
            return
        }

        let frontResult = _SLPSSetFrontProcessWithOptions(
            &psn,
            cgWindowID,
            SLPSMode.userGenerated.rawValue
        )
        recordRaiseTrace("hybrid _SLPSSetFrontProcessWithOptions pid=\(pid) cgID=\(cgWindowID) result=\(frontResult.rawValue)")

        postMakeKeyWindowEvents(psn: &psn, cgWindowID: cgWindowID)
        let raised = AXUIElementPerformAction(elementBox.element, kAXRaiseAction as CFString)
        recordRaiseTrace("hybrid AXRaise pid=\(pid) cgID=\(cgWindowID) result=\(raised.rawValue)")

        DispatchQueue.main.async {
            app.activate()
            recordRaiseTrace("hybrid app.activate pid=\(pid) cgID=\(cgWindowID)")
        }
    }

    // MARK: - SLPS-Only Fallback

    private static func performSLPSOnlyRaise(cgWindowID: CGWindowID, pid: pid_t) {
        _ = CGS_CONNECTION

        guard let app = NSRunningApplication(processIdentifier: pid) else {
            recordRaiseTrace("slpsOnly no app pid=\(pid) cgID=\(cgWindowID)")
            return
        }

        var psn = ProcessSerialNumber()
        let psnResult = _GetProcessForPID(pid, &psn)
        guard psnResult == noErr else {
            recordRaiseTrace("slpsOnly GetProcessForPID failed pid=\(pid) err=\(psnResult)")
            return
        }
        let frontResult = _SLPSSetFrontProcessWithOptions(
            &psn,
            cgWindowID,
            SLPSMode.userGenerated.rawValue
        )
        recordRaiseTrace("slpsOnly _SLPSSetFrontProcessWithOptions pid=\(pid) cgID=\(cgWindowID) result=\(frontResult.rawValue)")
        postMakeKeyWindowEvents(psn: &psn, cgWindowID: cgWindowID)

        DispatchQueue.main.async {
            app.activate()
            recordRaiseTrace("slpsOnly app.activate pid=\(pid) cgID=\(cgWindowID)")
        }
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
        recordRaiseTrace("deminimize title='\(title)' result=\(result.rawValue)")
    }
}

private func recordRaiseTrace(_ line: String) {
    raiseTraceQueue.async {
        let url = URL(fileURLWithPath: "/tmp/option-tab-raise-trace.log")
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
