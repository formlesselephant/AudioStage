import AppKit

/// Stays open while the user changes one thing after another. A system menu closes on every
/// choice, and a popover always draws an arrow, so this is a plain panel with system controls.
@MainActor
final class ControlPanel: NSPanel, NSWindowDelegate {
    static let width: CGFloat = 360
    /// Long names may widen it this far.
    static let maxWidth: CGFloat = 440

    var onClose: () -> Void = {}
    /// The status item toggles the panel itself, so a click there must not close it first.
    var ignoresClick: (NSPoint) -> Bool = { _ in false }
    /// For rows whose control cannot carry a key of its own.
    var onCommandKey: (String) -> Bool = { _ in false }
    private var clickMonitors: [Any] = []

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

        // The same glass and corners as a system menu.
        let glass = NSGlassEffectView()
        glass.cornerRadius = 13
        glass.contentView = content
        // With the keyboard focus the glass adds a shadow of its own, which would fill the corners.
        let shape = NSView()
        shape.wantsLayer = true
        shape.layer?.cornerRadius = glass.cornerRadius
        shape.layer?.cornerCurve = .continuous
        shape.layer?.masksToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        shape.addSubview(glass)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: shape.topAnchor),
            glass.leadingAnchor.constraint(equalTo: shape.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: shape.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: shape.bottomAnchor),
            content.topAnchor.constraint(equalTo: glass.topAnchor),
            content.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.width),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxWidth)
        ])
        contentView = shape
        NotificationCenter.default.addObserver(self, selector: #selector(applicationLeft),
                                               name: NSApplication.didResignActiveNotification, object: nil)
    }

    override var canBecomeKey: Bool { true }

    func open(below anchor: NSRect, on screen: NSScreen?) {
        place(below: anchor, on: screen)
        makeKeyAndOrderFront(nil)
        refreshShadow()
        guard clickMonitors.isEmpty else { return }
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: buttons) { [weak self] _ in
            MainActor.assumeIsolated { self?.clicked(in: nil) }
        }
        // Clicks on the app's own windows never reach the global monitor.
        let own = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
            let window = event.window
            MainActor.assumeIsolated { if let window { self?.clicked(in: window) } }
            return event
        }
        clickMonitors = [elsewhere, own].compactMap { $0 }
    }

    /// Menus and the status item sit at the panel's level or above and belong to it.
    private func clicked(in window: NSWindow?) {
        if let window, window === self || window.level.rawValue >= level.rawValue { return }
        guard !ignoresClick(NSEvent.mouseLocation) else { return }
        dismiss()
    }

    @objc private func applicationLeft() { dismiss() }

    /// Rows come and go and names change length, so keep the top left corner where it is.
    func fit() {
        guard let contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let fitting = contentView.fittingSize
        let size = NSSize(width: ceil(fitting.width), height: fitting.height)
        guard abs(size.height - frame.height) > 0.5 || abs(size.width - frame.width) > 0.5 else { return }
        var x = frame.minX
        if isVisible, let visible = screen?.visibleFrame { x = max(visible.minX + 8, min(x, visible.maxX - size.width - 8)) }
        setFrame(NSRect(x: x, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
        refreshShadow()
    }

    /// The shadow follows the glass, which only has its new shape once it has been drawn.
    private func refreshShadow() {
        DispatchQueue.main.async { [weak self] in
            self?.displayIfNeeded()
            self?.invalidateShadow()
        }
    }

    func dismiss() {
        guard isVisible else { return }
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors = []
        orderOut(nil)
        onClose()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(), onCommandKey(key) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    /// One of the app's own windows may take the keyboard without closing the panel. Another
    /// app or a dialog may not. Who took it is only known once the change is over.
    func windowDidResignKey(_ notification: Notification) {
        RunLoop.main.perform(inModes: [.common, .modalPanel]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isKeyWindow, !self.ignoresClick(NSEvent.mouseLocation),
                      NSApp.keyWindow == nil || NSApp.modalWindow != nil else { return }
                self.dismiss()
            }
        }
    }

    private func place(below anchor: NSRect, on screen: NSScreen?) {
        fit()
        let visible = (screen ?? .main)?.visibleFrame ?? anchor
        // Measured from a system menu under a status item.
        let x = min(max(anchor.minX - 5, visible.minX + 8), visible.maxX - frame.width - 8)
        setFrameTopLeftPoint(NSPoint(x: x, y: min(anchor.minY, visible.maxY) - 1))
    }
}

extension NSWindow {
    /// For a default position only: a window the user has placed stays where it is.
    func moveClearOfControlPanel() {
        guard let panel = NSApp.windows.first(where: { $0 is ControlPanel && $0.isVisible }),
              frame.intersects(panel.frame), let visible = panel.screen?.visibleFrame else { return }
        let left = panel.frame.minX - frame.width - 8
        setFrameOrigin(NSPoint(x: left >= visible.minX ? left : panel.frame.maxX + 8, y: frame.minY))
    }
}

/// Reports every half decibel while dragging and says once when the user lets go.
@MainActor
final class GainSlider: NSView {
    private final class Slider: NSSlider {
        var isTracking = false
        var onRelease: () -> Void = {}

        /// Past the right edge the stock control has flipped between both ends on a real Mac,
        /// so while the pointer drags, where it really is decides.
        func pin() {
            guard let window else { return }
            let x = convert(window.mouseLocationOutsideOfEventStream, from: nil).x - bounds.minX
            let value = GainSlider.pinned(doubleValue, pointer: x, width: bounds.width, range: minValue...maxValue)
            if value != doubleValue { doubleValue = value }
        }

        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            isTracking = true
            super.mouseDown(with: event)
            pin()
            isTracking = false
            onRelease()
        }
    }

    private let slider = Slider()
    var track: NSSlider { slider }
    private let nameLabel: NSTextField
    let valueLabel = NSTextField(labelWithString: "")
    let resetButton = NSButton()
    private var lastSent: Float?
    private var shown: Float?
    var onChange: (_ db: Float, _ finished: Bool) -> Void = { _, _ in }

    /// `accessory` sits on the name's line, in the panel's action column.
    init(range: ClosedRange<Float>, label: String, accessory: NSView? = nil) {
        nameLabel = NSTextField(labelWithString: label)
        super.init(frame: .zero)
        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.textColor = .labelColor
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.neutralValue = 0
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changed)
        slider.setAccessibilityLabel(label)
        slider.onRelease = { [weak self] in self?.send(finished: true) }
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        valueLabel.textColor = .labelColor
        valueLabel.alignment = .right
        resetButton.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: "Reset to 0 dB")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        resetButton.imagePosition = .imageOnly
        resetButton.bezelStyle = .accessoryBarAction
        resetButton.showsBorderOnlyWhileMouseInside = true
        resetButton.controlSize = .small
        resetButton.contentTintColor = .secondaryLabelColor
        resetButton.toolTip = "Reset to 0 dB"
        resetButton.setAccessibilityLabel("Reset \(label) to 0 dB")
        resetButton.target = self
        resetButton.action = #selector(reset)
        resetButton.isHidden = true
        for view in [nameLabel, slider, valueLabel, resetButton] + [accessory].compactMap({ $0 }) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // The name's line is as tall as a button, with or without one.
        let line = NSButton(title: "Match", target: nil, action: nil).intrinsicContentSize.height
        NSLayoutConstraint.activate([
            nameLabel.centerYAnchor.constraint(equalTo: topAnchor, constant: line / 2),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                 constant: -(PanelColumns.action + PanelColumns.spacing)),
            valueLabel.firstBaselineAnchor.constraint(equalTo: nameLabel.firstBaselineAnchor),
            valueLabel.widthAnchor.constraint(equalToConstant: 66),
            resetButton.trailingAnchor.constraint(equalTo: valueLabel.leadingAnchor),
            resetButton.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            resetButton.widthAnchor.constraint(equalToConstant: 16),
            resetButton.heightAnchor.constraint(equalToConstant: 16),
            slider.topAnchor.constraint(equalTo: topAnchor, constant: line + 4),
            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor),
            slider.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        if let accessory {
            NSLayoutConstraint.activate([
                accessory.trailingAnchor.constraint(equalTo: trailingAnchor),
                accessory.widthAnchor.constraint(equalToConstant: PanelColumns.action),
                accessory.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor)
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var isEnabled: Bool {
        get { slider.isEnabled }
        set { slider.isEnabled = newValue; resetButton.isEnabled = newValue }
    }

    /// A refresh must not pull the knob away from the pointer.
    func show(_ db: Float) {
        guard !slider.isTracking else { return }
        slider.floatValue = db
        shown = slider.floatValue
        lastSent = db
        display(db)
    }

    private func display(_ db: Float) {
        valueLabel.stringValue = PreferencesStore.formattedOutputGainDB(db)
        resetButton.isHidden = abs(db) < 0.05
    }

    /// The same path as letting go of the knob at 0 dB.
    @objc private func reset() {
        slider.floatValue = 0
        send(finished: true)
    }

    /// A knob that has not moved keeps its exact value, such as one set by loudness matching.
    private var stepped: Float {
        slider.floatValue == shown ? slider.floatValue : (slider.floatValue * 2).rounded() / 2
    }

    nonisolated static func pinned(_ value: Double, pointer x: CGFloat, width: CGFloat,
                                   range: ClosedRange<Double>) -> Double {
        x > width ? range.upperBound : x < 0 ? range.lowerBound : value
    }

    @objc private func changed() {
        if slider.isTracking { slider.pin() }
        send(finished: !slider.isTracking)
    }

    private func send(finished: Bool) {
        let db = stepped
        display(db)
        guard finished || db != lastSent else { return }
        lastSent = db
        onChange(db, finished)
    }
}
