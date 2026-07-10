import AppKit
import OptionTabCore

final class SwitcherOverlayWindowController {
    private let layout = OverlayLayout()
    private var panel: NSPanel?
    private weak var blurView: RoundedVisualEffectView?
    private weak var selectionHighlightView: SelectionHighlightView?
    private var itemViews: [Int: SwitcherItemView] = [:]
    private var selectedWindowID: Int?
    private var selectionStep = 0
    private var animationSequence = SelectionAnimationSequence()

    var currentPanel: NSPanel? { panel }

    func show(items: [VisibleWindowItem], runtimeItems: [Int: RuntimeWindowItem], selectedWindowID: Int?) {
        let panel = panel ?? makePanel()
        self.panel = panel

        let content = makeContent(items: items, runtimeItems: runtimeItems)
        panel.contentView = content
        let panelFrame = position(panel: panel, itemCount: items.count)
        applyMetrics(to: content, itemCount: items.count, containerWidth: panelFrame.width)
        content.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        panel.makeKey()
        select(windowID: selectedWindowID)
    }

    func select(windowID: Int?) {
        let changed = selectedWindowID != windowID
        selectedWindowID = windowID
        if changed {
            selectionStep += 1
        }

        for (id, view) in itemViews {
            view.isSelected = id == windowID
        }

        guard let windowID,
              let view = itemViews[windowID],
              let blurView,
              let selectionHighlightView else {
            return
        }

        blurView.layoutSubtreeIfNeeded()
        let targetFrame = blurView.convert(view.bounds, from: view).insetBy(dx: -4, dy: -4)
        if changed {
            selectionHighlightView.move(to: targetFrame, animation: animationSequence.next())
        } else {
            selectionHighlightView.frame = targetFrame
        }
    }

    func hideImmediate(relinquishingKey: Bool) {
        if relinquishingKey {
            (panel as? OverlayPanel)?.canBecomeKeyOverride = false
        }
        panel?.orderOut(nil)
        (panel as? OverlayPanel)?.canBecomeKeyOverride = true
        selectionHighlightView?.removeFromSuperview()
        blurView = nil
        selectionHighlightView = nil
        itemViews.removeAll()
        selectedWindowID = nil
        selectionStep = 0
    }

    func hide() {
        panel?.orderOut(nil)
        selectionHighlightView?.removeFromSuperview()
        blurView = nil
        selectionHighlightView = nil
        itemViews.removeAll()
        selectedWindowID = nil
        selectionStep = 0
    }

    private func makePanel() -> NSPanel {
        let panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 180),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }

    private func makeContent(items: [VisibleWindowItem], runtimeItems: [Int: RuntimeWindowItem]) -> NSView {
        itemViews.removeAll()

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        let blur = RoundedVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.wantsLayer = true
        blur.cornerRadius = 18
        blur.layer?.borderWidth = 0.5
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        blur.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        blurView = blur

        let highlight = SelectionHighlightView()
        highlight.translatesAutoresizingMaskIntoConstraints = true
        highlight.frame = .zero
        blur.addSubview(highlight)
        selectionHighlightView = highlight

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.identifier = NSUserInterfaceItemIdentifier("OptionTabStack")

        for item in items {
            let runtimeItem = runtimeItems[item.window.id]
            let view = SwitcherItemView(
                appName: item.app.appName,
                title: item.window.title,
                icon: runtimeItem?.icon
            )
            itemViews[item.window.id] = view
            stack.addArrangedSubview(view)
        }

        blur.addSubview(stack)
        container.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            blur.topAnchor.constraint(equalTo: container.topAnchor),
            blur.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            stack.topAnchor.constraint(equalTo: blur.topAnchor),
            stack.bottomAnchor.constraint(equalTo: blur.bottomAnchor)
        ])

        return container
    }

    private func position(panel: NSPanel, itemCount: Int) -> NSRect {
        let frame = layout.overlayFrame(
            itemCount: itemCount,
            screens: NSScreen.screens.map { ScreenFrame(nsRect: $0.visibleFrame) },
            pointer: ScreenPoint(nsPoint: NSEvent.mouseLocation)
        )
        let nsFrame = NSRect(overlayFrame: frame)
        panel.setFrame(nsFrame, display: true)
        return nsFrame
    }

    private func applyMetrics(to content: NSView, itemCount: Int, containerWidth: CGFloat) {
        let metrics = layout.itemMetrics(itemCount: itemCount, containerWidth: containerWidth)
        if let stack = content.firstSubview(withIdentifier: "OptionTabStack") as? NSStackView {
            stack.spacing = metrics.spacing
        }
        for view in itemViews.values {
            view.setSize(width: metrics.itemWidth, height: metrics.itemHeight)
        }
    }
}

private extension NSView {
    func firstSubview(withIdentifier identifier: String) -> NSView? {
        if self.identifier?.rawValue == identifier {
            return self
        }
        for subview in subviews {
            if let match = subview.firstSubview(withIdentifier: identifier) {
                return match
            }
        }
        return nil
    }
}

private final class RoundedVisualEffectView: NSVisualEffectView {
    var cornerRadius: CGFloat = 16 {
        didSet { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let path = CGPath(
            roundedRect: bounds,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
        let mask = CAShapeLayer()
        mask.path = path
        layer?.mask = mask
    }
}

private extension ScreenFrame {
    init(nsRect: NSRect) {
        self.init(x: nsRect.origin.x, y: nsRect.origin.y, width: nsRect.width, height: nsRect.height)
    }
}

private extension ScreenPoint {
    init(nsPoint: NSPoint) {
        self.init(x: nsPoint.x, y: nsPoint.y)
    }
}

private extension NSRect {
    init(overlayFrame: OverlayFrame) {
        self.init(x: overlayFrame.x, y: overlayFrame.y, width: overlayFrame.width, height: overlayFrame.height)
    }
}

final class SwitcherItemView: NSView {
    private var widthConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?
    private var iconWidthConstraint: NSLayoutConstraint?
    private var iconHeightConstraint: NSLayoutConstraint?
    private var titleWidthConstraint: NSLayoutConstraint?
    private var appWidthConstraint: NSLayoutConstraint?
    private let imageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let appLabel = NSTextField(labelWithString: "")

    var isSelected = false {
        didSet {
            layer?.backgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor
                : NSColor.black.withAlphaComponent(0.35).cgColor
            layer?.borderColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.6).cgColor
                : NSColor.white.withAlphaComponent(0.08).cgColor
            titleLabel.textColor = isSelected ? .white : NSColor.white.withAlphaComponent(0.95)
            appLabel.textColor = isSelected
                ? NSColor.white.withAlphaComponent(0.95)
                : NSColor.white.withAlphaComponent(0.75)
            imageView.alphaValue = isSelected ? 1 : 0.95
        }
    }

    init(appName: String, title: String, icon: NSImage?) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor

        imageView.image = icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        titleLabel.alignment = .center

        appLabel.stringValue = appName
        appLabel.font = .systemFont(ofSize: 10, weight: .regular)
        appLabel.textColor = NSColor.white.withAlphaComponent(0.7)
        appLabel.lineBreakMode = .byTruncatingTail
        appLabel.maximumNumberOfLines = 1
        appLabel.alignment = .center

        let stack = NSStackView(views: [imageView, titleLabel, appLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        widthConstraint = widthAnchor.constraint(equalToConstant: 124)
        heightConstraint = heightAnchor.constraint(equalToConstant: 128)
        iconWidthConstraint = imageView.widthAnchor.constraint(equalToConstant: 42)
        iconHeightConstraint = imageView.heightAnchor.constraint(equalToConstant: 42)
        titleWidthConstraint = titleLabel.widthAnchor.constraint(equalToConstant: 104)
        appWidthConstraint = appLabel.widthAnchor.constraint(equalToConstant: 104)

        NSLayoutConstraint.activate([
            widthConstraint!,
            heightConstraint!,
            iconWidthConstraint!,
            iconHeightConstraint!,
            titleWidthConstraint!,
            appWidthConstraint!,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func setSize(width: Double, height: Double) {
        let width = CGFloat(width)
        let height = CGFloat(height)
        widthConstraint?.constant = width
        heightConstraint?.constant = height

        let iconSize = max(24, min(64, width * 0.42))
        iconWidthConstraint?.constant = iconSize
        iconHeightConstraint?.constant = iconSize
        titleWidthConstraint?.constant = max(28, width - 20)
        appWidthConstraint?.constant = max(28, width - 20)

        let scale = width / 124.0
        titleLabel.font = .systemFont(ofSize: max(9, min(15, 12 * scale)), weight: .medium)
        appLabel.font = .systemFont(ofSize: max(8, min(12, 10 * scale)), weight: .regular)
    }

    private func recordAnimationTrace(_ animation: SelectionAnimation) {
        let line = [
            Date().description,
            "animation=\(animation.name)",
            "duration=\(animation.duration)",
            "xOffset=\(animation.xOffset)",
            "yOffset=\(animation.yOffset)",
            "scale=\(animation.scale)",
            "rotation=\(animation.rotationDegrees)"
        ].joined(separator: " ") + "\n"

        DispatchQueue.global(qos: .utility).async {
            let url = URL(fileURLWithPath: "/tmp/option-tab-animation-trace.log")
            guard let data = line.data(using: .utf8) else { return }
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

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class SelectionHighlightView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 2
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        layer?.shadowColor = NSColor.controlAccentColor.withAlphaComponent(0.4).cgColor
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 16
        layer?.shadowOffset = .zero
    }

    func move(to frame: NSRect, animation: SelectionAnimation) {
        guard let layer else {
            self.frame = frame
            return
        }

        if self.frame == .zero {
            self.frame = frame
        }

        recordAnimationTrace(animation)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = animation.duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().frame = frame
        }

        layer.removeAnimation(forKey: "selectionHighlightTransform")
        let lifted = CATransform3DConcat(
            CATransform3DMakeTranslation(CGFloat(animation.xOffset), CGFloat(animation.yOffset), 0),
            CATransform3DMakeScale(CGFloat(animation.scale), CGFloat(animation.scale), 1)
        )
        let tilted = CATransform3DRotate(lifted, CGFloat(animation.rotationDegrees * .pi / 180), 0, 0, 1)

        let keyframes = CAKeyframeAnimation(keyPath: "transform")
        keyframes.values = [
            CATransform3DIdentity,
            tilted,
            CATransform3DMakeScale(CGFloat(animation.settleScale), CGFloat(animation.settleScale), 1),
            CATransform3DIdentity
        ]
        keyframes.keyTimes = [0, 0.4, 0.72, 1]
        keyframes.duration = animation.duration
        keyframes.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeOut)
        ]
        layer.add(keyframes, forKey: "selectionHighlightTransform")
    }

    private func recordAnimationTrace(_ animation: SelectionAnimation) {
        let line = [
            Date().description,
            "highlightAnimation=\(animation.name)",
            "duration=\(animation.duration)",
            "xOffset=\(animation.xOffset)",
            "yOffset=\(animation.yOffset)",
            "scale=\(animation.scale)",
            "rotation=\(animation.rotationDegrees)"
        ].joined(separator: " ") + "\n"

        DispatchQueue.global(qos: .utility).async {
            let url = URL(fileURLWithPath: "/tmp/option-tab-animation-trace.log")
            guard let data = line.data(using: .utf8) else { return }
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

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class OverlayPanel: NSPanel {
    var canBecomeKeyOverride: Bool = true

    override var canBecomeKey: Bool { canBecomeKeyOverride }
}
