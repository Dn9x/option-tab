import AppKit
import CoreGraphics
import Foundation

/// Tracks Option-key press and release events system-wide.
///
/// Runs from app launch and is never stopped, giving AppDelegate a reliable way to
/// detect whether Option was pressed or released while window enumeration is in flight
/// or while the overlay is visible. Requires Accessibility permission.
final class OptionKeyMonitor {

    private(set) var lastReleaseAt: Date?
    private var monitor: Any?

    var onOptionPressed: (() -> Void)?
    var onOptionReleased: (() -> Void)?

    /// Installs the always-on global monitor for Option press/release detection.
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            guard let self else { return }
            let optionDown = event.modifierFlags.contains(.option)
            if optionDown {
                self.onOptionPressed?()
            } else {
                self.lastReleaseAt = Date()
                self.onOptionReleased?()
            }
        }
    }

    /// Returns `true` if an Option-release was observed strictly after `since`, then clears it.
    func consumeReleaseAfter(_ since: Date) -> Bool {
        guard let last = lastReleaseAt, last > since else { return false }
        lastReleaseAt = nil
        return true
    }

    /// Returns `true` if the Option key is currently physically pressed.
    static func isOptionCurrentlyDown() -> Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
    }
}
