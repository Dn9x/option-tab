import AppKit
import ApplicationServices
import CoreGraphics

/// Monitors Accessibility and Screen Recording permission state.
///
/// Accessibility is required for basic operation. Screen Recording is optional and
/// unlocks cross-Space window discovery via `CGWindowListCopyWindowInfo`. The monitor
/// polls both permissions on a one-second timer and notifies its delegate on changes.
final class PermissionsMonitor {
    weak var delegate: PermissionsMonitorDelegate?

    private(set) var isAccessibilityGranted: Bool = AXIsProcessTrusted()
    private(set) var isScreenRecordingGranted: Bool = CGPreflightScreenCaptureAccess()
    private var pollingTimer: Timer?

    /// Starts polling permission state every second.
    func startPolling() {
        stopPolling()
        // Fire an immediate check so the initial delegate call reflects reality.
        checkPermissions()

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkPermissions()
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        pollingTimer = timer
    }

    /// Stops the polling timer.
    func stopPolling() {
        pollingTimer?.invalidate()
        pollingTimer = nil
    }

    /// Requests Screen Recording access from the user.
    ///
    /// Triggers the system TCC prompt on first launch. Subsequent calls return the
    /// cached decision without prompting. Returns whether access is now granted.
    @discardableResult
    func requestScreenRecordingAccess() -> Bool {
        let granted = CGRequestScreenCaptureAccess()
        if granted != isScreenRecordingGranted {
            isScreenRecordingGranted = granted
            notifyDelegate()
            delegate?.permissionsMonitorScreenRecordingChanged(self)
        }
        return granted
    }

    /// Opens the Screen Recording pane in System Settings.
    func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func checkPermissions() {
        let currentAX = AXIsProcessTrusted()
        let currentSC = CGPreflightScreenCaptureAccess()

        let changed = currentAX != isAccessibilityGranted || currentSC != isScreenRecordingGranted
        isAccessibilityGranted = currentAX
        isScreenRecordingGranted = currentSC

        if changed {
            notifyDelegate()
            if currentSC != isScreenRecordingGranted {
                delegate?.permissionsMonitorScreenRecordingChanged(self)
            }
        }
    }

    private func notifyDelegate() {
        delegate?.permissionsMonitor(
            self,
            accessibilityGranted: isAccessibilityGranted,
            screenRecordingGranted: isScreenRecordingGranted
        )
    }
}

protocol PermissionsMonitorDelegate: AnyObject {
    /// Called whenever either permission state changes.
    func permissionsMonitor(
        _ monitor: PermissionsMonitor,
        accessibilityGranted: Bool,
        screenRecordingGranted: Bool
    )

    /// Called specifically when Screen Recording state changes.
    func permissionsMonitorScreenRecordingChanged(_ monitor: PermissionsMonitor)
}
