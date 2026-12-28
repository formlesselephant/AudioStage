import AppKit

/// Stays open while the user changes one thing after another. A system menu closes on every
/// choice, and a popover always draws an arrow, so this is a plain panel with system controls.
@MainActor
final class ControlPanel: NSPanel, NSWindowDelegate {
    static let width: CGFloat = 330

    var onClose: () -> Void = {}
    /// The status item toggles the panel itself, so a click there must not close it first.
    var ignoresClick: (NSPoint) -> Bool = { _ in false }
    /// For rows whose control cannot carry a key of its own.
    var onCommandKey: (String) -> Bool = { _ in false }
    private var outsideClicks: Any?

    init(content: NSView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        title = "AudioStage"
        delegate = self

        // The mask shapes the window itself, so the system shadow follows the corners.
        let background = NSVisualEffectView()
        background.material = .menu
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.mask(radius: 12)
        content.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: Self.width)
        ])
        contentView = background
    }

    override var canBecomeKey: Bool { true }

    func open(below anchor: NSRect, on screen: NSScreen?) {
        place(below: anchor, on: screen)
        makeKeyAndOrderFront(nil)
        guard outsideClicks == nil else { return }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.ignoresClick(NSEvent.mouseLocation) else { return }
                self.dismiss()
            }
        }
    }

    /// Rows come and go, so keep the top edge where it is.
    func fit() {
        guard let contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let size = NSSize(width: Self.width, height: contentView.fittingSize.height)
        guard abs(size.height - frame.height) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
        invalidateShadow()
    }

    func dismiss() {
        guard isVisible else { return }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        orderOut(nil)
        onClose()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(), onCommandKey(key) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    func windowDidResignKey(_ notification: Notification) {
        guard !ignoresClick(NSEvent.mouseLocation) else { return }
        dismiss()
    }

    private func place(below anchor: NSRect, on screen: NSScreen?) {
        fit()
        let visible = (screen ?? .main)?.visibleFrame ?? anchor
        let x = min(max(anchor.minX, visible.minX + 8), visible.maxX - Self.width - 8)
        setFrameTopLeftPoint(NSPoint(x: x, y: min(anchor.minY, visible.maxY) - 6))
    }

    private static func mask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Reports every half decibel while dragging and says once when the user lets go.
@MainActor
final class GainSlider: NSView {
    private final class Slider: NSSlider {
        var isTracking = false
        var onRelease: () -> Void = {}
        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            isTracking = true
            super.mouseDown(with: event)
            isTracking = false
            onRelease()
        }
    }

    private let slider = Slider()
    private let valueLabel = NSTextField(labelWithString: "")
    private var lastSent: Float?
    private var shown: Float?
    var onChange: (_ db: Float, _ finished: Bool) -> Void = { _, _ in }

    init(range: ClosedRange<Float>, label: String) {
        super.init(frame: .zero)
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.neutralValue = 0
        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changed)
        slider.setAccessibilityLabel(label)
        slider.onRelease = { [weak self] in self?.send(finished: true) }
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        for view in [slider, valueLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
            slider.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            valueLabel.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 6),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            valueLabel.widthAnchor.constraint(equalToConstant: 54),
            heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var isEnabled: Bool {
        get { slider.isEnabled }
        set { slider.isEnabled = newValue }
    }

    /// A refresh must not pull the knob away from the pointer.
    func show(_ db: Float) {
        guard !slider.isTracking else { return }
        slider.floatValue = db
        shown = slider.floatValue
        lastSent = db
        valueLabel.stringValue = PreferencesStore.formattedOutputGainDB(db)
    }

    /// A knob that has not moved keeps its exact value, such as one set by loudness matching.
    private var stepped: Float {
        slider.floatValue == shown ? slider.floatValue : (slider.floatValue * 2).rounded() / 2
    }

    @objc private func changed() { send(finished: !slider.isTracking) }

    private func send(finished: Bool) {
        let db = stepped
        valueLabel.stringValue = PreferencesStore.formattedOutputGainDB(db)
        guard finished || db != lastSent else { return }
        lastSent = db
        onChange(db, finished)
    }
}
