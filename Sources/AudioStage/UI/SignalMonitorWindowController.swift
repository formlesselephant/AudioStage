import AppKit
import Foundation

@MainActor
struct SignalMonitorState: Sendable {
    var isRunning: Bool = false
    /// Mode and room, or why nothing plays.
    var title: String = "Standby"
    var chainSummary: String = "Standby"
    var telemetry: RenderTelemetrySnapshot = RenderTelemetrySnapshot()
}

@MainActor
private final class SignalMonitorPanel: NSPanel {
    var onCommandB: () -> Void = {}
    var onCommandE: () -> Void = {}
    var onCommandM: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }

        switch key {
        case "w":
            performClose(nil)
            return true
        case "m":
            onCommandM()
            return true
        case "b":
            onCommandB()
            return true
        case "e":
            onCommandE()
            return true
        case "q":
            NSApp.terminate(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}

/// The signal monitor: the sound field, with names and readings while the pointer is over it.
@MainActor
final class SignalMonitorWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = NSWindow.FrameAutosaveName("AudioStageSignalMonitorWindowV3")
    // The canvas size is also the smallest: below it the readings no longer fit.
    private static let minWidth: CGFloat = 340.0
    private static let minHeight: CGFloat = 284.0
    private static let maxWidth: CGFloat = 820.0
    private static let maxHeight: CGFloat = 620.0

    private var panel: SignalMonitorPanel?
    private let pin: WindowPin
    private var refreshTimer: Timer?

    /// Names and readings stay out of the way until the pointer is over the window.
    private let chainLabel = NSTextField(labelWithString: "")
    /// One fixed-width place per reading, so a changing number never moves the others.
    private let readingLabels = (0..<5).map { _ in NSTextField(labelWithString: "") }
    private lazy var readingsRow = NSStackView(views: readingLabels)
    /// Each holds the longest value it is likely to show.
    private static let readingWidths = ["", "88.8 ms", "Load 88%", "Peak -88.8 dB", "Delta -88.8 dB"].map {
        let label = NSTextField(labelWithString: $0)
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        return label.intrinsicContentSize.width.rounded(.up) + 4
    }
    private var isHovering = false
    private let footer = NSStackView()
    private let fieldView = SoundFieldView()
    private let fieldButton = NSButton(frame: NSRect(x: 2, y: 1, width: 24, height: 22))
    private var showsSoundField: Bool
    var onSoundFieldChanged: (Bool) -> Void = { _ in }
    private let badge = NSButton(title: "", target: nil, action: nil)

    var stateProvider: () -> SignalMonitorState = { SignalMonitorState() }
    var onVisibilityChanged: (Bool) -> Void = { _ in }
    var onResetClipCount: () -> Void = {}
    var onShortcutToggleBypass: () -> Void = {}
    var onShortcutOpenPluginWindow: () -> Void = {}

    init(pin: WindowPin, showsSoundField: Bool = true) {
        self.pin = pin
        self.showsSoundField = showsSoundField
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let targetPanel = ensurePanel()
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
        onVisibilityChanged(true)
        startTimer()
        pollAndRender()
    }

    func hide() {
        stopTimer()
        fieldView.reset()
        isHovering = false // No exit event arrives for a window that goes away.
        fieldView.showsNames = false
        footer.alphaValue = 0
        panel?.orderOut(nil)
        onVisibilityChanged(false)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    /// Nothing to draw or measure while the window is fully covered or on another Space.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let panel, panel.isVisible else { return }
        let seen = panel.occlusionState.contains(.visible)
        guard seen != (refreshTimer != nil) else { return }
        if seen {
            onVisibilityChanged(true)
            startTimer()
        } else {
            stopTimer()
            fieldView.reset()
            onVisibilityChanged(false)
        }
    }

    // MARK: - Private

    private func startTimer() {
        stopTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAndRender() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func pollAndRender() {
        let state = stateProvider()
        let t = state.telemetry

        // Without a running chain the reason belongs on screen: empty meters are not silence.
        let showsText = isHovering || !state.isRunning
        fieldView.showsNames = isHovering
        if footer.alphaValue != (showsText ? 1 : 0) { footer.animator().alphaValue = showsText ? 1 : 0 }
        if showsText {
            let font = chainLabel.font ?? .systemFont(ofSize: 10)
            chainLabel.stringValue = Self.chainLines(state.chainSummary, width: (panel?.contentView?.bounds.width ?? Self.minWidth) - 24) {
                ($0 as NSString).size(withAttributes: [.font: font]).width
            }.joined(separator: "\n")
            chainLabel.toolTip = state.chainSummary
            let readings = state.isRunning ? Self.readings(t) : []
            for (index, label) in readingLabels.enumerated() {
                label.stringValue = index < readings.count ? readings[index] : ""
            }
        }
        if panel?.title != state.title { panel?.title = state.title }

        let multichannel = state.isRunning && t.isDiscreteAtmos && t.isLiveMultichannel
        fieldView.update(
            isRunning: state.isRunning,
            isMultichannel: multichannel,
            stereoMask: state.isRunning && !multichannel && t.isStereoSpatialized && t.stereoSpeakerMask != 0
                ? t.stereoSpeakerMask : 0b0000_0011,
            channelRMS: t.channelRMS,
            peakL: t.outPeakL,
            peakR: t.outPeakR
        )

        if t.clipCount > 0 {
            showBadge("Clip · \(t.clipCount)", .systemOrange, "Click to clear")
        } else if state.isRunning && t.dspLoadPercent >= 80 {
            showBadge("High Load", .systemRed, "Processing is close to its time limit")
        } else if state.isRunning && (!t.isBypassed || t.isDiscreteAtmos) && t.limiterGRdB <= -0.1 {
            showBadge("Limiting", .systemYellow, String(format: "Peaks reduced by %.1f dB", -t.limiterGRdB))
        } else {
            badge.isHidden = true
        }
        badge.isEnabled = t.clipCount > 0
    }

    private func showBadge(_ title: String, _ color: NSColor, _ help: String) {
        badge.isHidden = false
        badge.title = title
        badge.toolTip = help
        badge.contentTintColor = color
        badge.layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
    }

    /// At most two lines, broken only at an arrow. A name is shortened only when it has to be.
    static func chainLines(_ chain: String, width: CGFloat, measure: (String) -> CGFloat) -> [String] {
        var nodes = chain.components(separatedBy: " → ")
        while true {
            var lines = [nodes[0]]
            for (index, node) in nodes.enumerated().dropFirst() {
                let longer = lines[lines.count - 1] + " → " + node
                // A line that is not the last one also ends with an arrow.
                if measure(longer + (index < nodes.count - 1 ? " →" : "")) <= width {
                    lines[lines.count - 1] = longer
                } else {
                    lines[lines.count - 1] += " →"
                    lines.append(node)
                }
            }
            if lines.count <= 2 && lines.allSatisfy({ measure($0) <= width }) { return lines }
            guard let longest = nodes.indices.max(by: { measure(nodes[$0]) < measure(nodes[$1]) }),
                  nodes[longest].count > 2 else { return Array(lines.prefix(2)) }
            nodes[longest] = nodes[longest].dropLast(nodes[longest].hasSuffix("…") ? 2 : 1) + "…"
        }
    }

    static func readings(_ t: RenderTelemetrySnapshot) -> [String] {
        let kHz = t.sampleRate / 1000
        let rate = abs(kHz.rounded() - kHz) < 0.05 ? "\(Int(kHz.rounded())) kHz" : String(format: "%.1f kHz", kHz)
        let processed = t.schedulingDelayFrames + t.limiterLookaheadFrames
        let frames = t.bufferFrames + (t.isBypassed && !t.isDiscreteAtmos ? 0 : processed)
        let delay = Double(frames) / max(8_000, t.sampleRate) * 1000
        let peak = max(t.outPeakL, t.outPeakR)
        var parts = [rate, String(format: "%.1f ms", delay),
                     String(format: "Load %.0f%%", max(0, min(99.9, t.dspLoadPercent))),
                     peak > 1e-5 ? String(format: "Peak %.1f dB", 20 * log10f(peak)) : "Peak -∞"]
        if let delta = t.gainDeltaDB {
            let rounded = (delta * 10).rounded() / 10
            parts.append(abs(rounded) < 0.05 ? "Delta 0.0 dB" : String(format: "Delta %+.1f dB", rounded))
        }
        return parts
    }

    private func ensurePanel() -> SignalMonitorPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = SignalMonitorPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.minWidth, height: Self.minHeight),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "Signal Monitor"
        newPanel.setAccessibilityLabel("Signal Monitor")
        // The title bar is part of the same surface.
        newPanel.titlebarAppearsTransparent = true
        newPanel.titlebarSeparatorStyle = .none
        newPanel.backgroundColor = SoundFieldPalette.background
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self
        newPanel.collectionBehavior = [.moveToActiveSpace]
        newPanel.contentMinSize = NSSize(width: Self.minWidth, height: Self.minHeight)
        newPanel.contentMaxSize = NSSize(width: Self.maxWidth, height: Self.maxHeight)
        newPanel.onCommandB = { [weak self] in
            self?.onShortcutToggleBypass()
        }
        newPanel.onCommandE = { [weak self] in
            self?.onShortcutOpenPluginWindow()
        }
        newPanel.onCommandM = { [weak self] in
            self?.hide()
        }

        let content = buildContentView()
        newPanel.contentView = content

        if !newPanel.setFrameUsingName(Self.frameAutosaveName) {
            newPanel.setContentSize(NSSize(width: Self.minWidth, height: Self.minHeight))
            newPanel.center()
            newPanel.moveClearOfControlPanel()
        } else {
            let currentContent = newPanel.contentRect(forFrameRect: newPanel.frame).size
            let clamped = NSSize(
                width: max(Self.minWidth, min(Self.maxWidth, currentContent.width)),
                height: max(Self.minHeight, min(Self.maxHeight, currentContent.height))
            )
            if abs(clamped.width - currentContent.width) > 0.5 || abs(clamped.height - currentContent.height) > 0.5 {
                newPanel.setContentSize(clamped)
            }
        }
        newPanel.setFrameAutosaveName(Self.frameAutosaveName)

        pin.install(on: newPanel)
        installFieldButton(on: newPanel)
        panel = newPanel
        return newPanel
    }

    private final class HoverView: NSView {
        var onHover: (Bool) -> Void = { _ in }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { onHover(true) }
        override func mouseExited(with event: NSEvent) { onHover(false) }
    }

    private func buildContentView() -> NSView {
        let root = HoverView(frame: NSRect(x: 0, y: 0, width: Self.minWidth, height: Self.minHeight))
        root.onHover = { [weak self] in self?.isHovering = $0 }

        for label in [chainLabel] + readingLabels {
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            label.textColor = SoundFieldPalette.text
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        chainLabel.maximumNumberOfLines = 2
        chainLabel.lineBreakMode = .byClipping
        for (index, (label, width)) in zip(readingLabels, Self.readingWidths).enumerated() {
            label.setContentHuggingPriority(.required, for: .horizontal)
            if index == 0 { label.setContentCompressionResistancePriority(.required, for: .horizontal) }
            // The sample rate changes too seldom to shift the others, so it takes only its own width.
            if index > 0 { label.widthAnchor.constraint(equalToConstant: width).isActive = true }
            label.alignment = index == 0 ? .left : .center
        }
        readingsRow.spacing = 5
        // Held to the bottom, so the readings stay put whether the chain takes one line or two.
        footer.addView(chainLabel, in: .bottom)
        footer.addView(readingsRow, in: .bottom)
        // The sound field places it by frame.
        footer.translatesAutoresizingMaskIntoConstraints = true
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 2
        footer.alphaValue = 0
        chainLabel.widthAnchor.constraint(equalTo: footer.widthAnchor, constant: -4).isActive = true
        badge.target = self
        badge.action = #selector(handleResetClipCount)
        badge.isBordered = false
        badge.isHidden = true
        badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4

        fieldView.footer = footer
        fieldView.showsField = showsSoundField
        for view in [fieldView, badge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            fieldView.topAnchor.constraint(equalTo: root.topAnchor),
            fieldView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            fieldView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            fieldView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            badge.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            badge.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            badge.heightAnchor.constraint(equalToConstant: 16)
        ])
        return root
    }

    /// Sits beside the pin and looks like it.
    private func installFieldButton(on window: NSWindow) {
        fieldButton.bezelStyle = .accessoryBarAction
        fieldButton.isBordered = false
        fieldButton.imagePosition = .imageOnly
        fieldButton.contentTintColor = .secondaryLabelColor
        fieldButton.target = self
        fieldButton.action = #selector(toggleSoundField)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 28, height: 24))
        fieldButton.autoresizingMask = [.minYMargin, .maxYMargin]
        container.addSubview(fieldButton)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = container
        window.addTitlebarAccessoryViewController(accessory)
        applySoundField()
    }

    @objc private func toggleSoundField() {
        showsSoundField.toggle()
        applySoundField()
        onSoundFieldChanged(showsSoundField)
    }

    private func applySoundField() {
        let title = showsSoundField ? "Hide Sound Field" : "Show Sound Field"
        let image = NSImage(systemSymbolName: showsSoundField ? "eye" : "eye.slash", accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        image?.isTemplate = true
        fieldButton.image = image
        fieldButton.toolTip = title
        fieldView.showsField = showsSoundField
    }

    @objc private func handleResetClipCount() {
        onResetClipCount()
        pollAndRender()
    }
}
