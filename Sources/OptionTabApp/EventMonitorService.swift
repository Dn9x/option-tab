import AppKit
import Foundation

/// Manages `NSEvent` global and local monitors used while the overlay is visible.
///
/// Global monitors capture events system-wide (needed because our panel is non-activating).
/// Local monitors capture events inside our own panel window. Requires Accessibility permission.
final class EventMonitorService {

    var onOptionReleased: (() -> Void)?
    var onTabPressed: (() -> Void)?
    var onShiftTabPressed: (() -> Void)?
    var onDownArrowPressed: (() -> Void)?
    var onUpArrowPressed: (() -> Void)?
    var onLeftArrowPressed: (() -> Void)?
    var onRightArrowPressed: (() -> Void)?
    var onEscapePressed: (() -> Void)?
    var onClickOutsideOverlay: (() -> Void)?
    var onMouseMoved: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    weak var overlayPanel: NSPanel?

    func start() {
        stop()

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.handleGlobalEvent(event)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .mouseMoved]) { [weak self] event in
            self?.handleLocalEvent(event)
            return event
        }
    }

    func stop() {
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
            globalMonitor = nil
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }

    private func handleGlobalEvent(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            handleFlagsChanged(event)
        case .keyDown:
            handleKeyDown(event)
        default:
            break
        }
    }

    private func handleLocalEvent(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            handleFlagsChanged(event)
        case .keyDown:
            handleKeyDown(event)
        case .leftMouseDown, .rightMouseDown:
            handleMouseDown(event)
        case .mouseMoved:
            onMouseMoved?()
        default:
            break
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        if !event.modifierFlags.contains(.option) {
            onOptionReleased?()
        }
    }

    private func handleKeyDown(_ event: NSEvent) {
        let flags = event.modifierFlags
        let isOptionHeld = flags.contains(.option)

        switch event.keyCode {
        case 48: // Tab
            if isOptionHeld {
                if flags.contains(.shift) {
                    onShiftTabPressed?()
                } else {
                    onTabPressed?()
                }
            }
        case 123: // Left arrow
            onLeftArrowPressed?()
        case 124: // Right arrow
            onRightArrowPressed?()
        case 125: // Down arrow
            onDownArrowPressed?()
        case 126: // Up arrow
            onUpArrowPressed?()
        case 53: // Escape
            onEscapePressed?()
        default:
            break
        }
    }

    private func handleMouseDown(_ event: NSEvent) {
        guard let panel = overlayPanel else {
            onClickOutsideOverlay?()
            return
        }
        if !panel.frame.contains(NSEvent.mouseLocation) {
            onClickOutsideOverlay?()
        }
    }
}
