import AppKit
import Foundation

@MainActor
struct SignalMonitorState: Sendable {
    var isRunning: Bool = false
    /// Mode and room, or why nothing plays.
    var title: String = "Standby"
    var chainSummary: String = "Standby"
    /// The stereo speakers of the chosen room, nil while Stage is off. Known even in silence.
    var roomMask: UInt16?
    var telemetry: RenderTelemetrySnapshot = RenderTelemetrySnapshot()
}

/// True for a few seconds after a block missed its time.
struct OverrunWatch {
    private var count: UInt64?
    private var seen = -Double.infinity

    mutating func isRecent(count new: UInt64, now: Double) -> Bool {
        // The first reading may hold overruns from long ago.
        if let count, new > count { seen = now }
        count = new
        return now - seen < 3
    }
}

/// A paused player stops the render callbacks, and the engine then holds its last levels.
struct CallbackWatch {
    private var count: UInt64?
    private var moved = -Double.infinity

    mutating func isStale(count new: UInt64, now: Double) -> Bool {
        // The first reading says nothing about whether callbacks still come.
        if let count, new != count { moved = now }
        count = new
        return now - moved >= 0.3
    }

    static func silenced(_ telemetry: RenderTelemetrySnapshot) -> RenderTelemetrySnapshot {
        var t = telemetry
        t.channelRMS = t.channelRMS.map { _ in 0 }
        t.outPeakL = 0
        t.outPeakR = 0
        t.gainDeltaDB = nil
        t.limiterGRdB = 0
        t.dspLoadPercent = 0
        t.dspPeakLoadPercent = 0
        return t
    }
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
    /// Where AppKit's autosave kept it, so that an older position still counts.
    static let frameKey = "NSWindow Frame AudioStageSignalMonitorWindowV3"
    // The smallest size: below it the readings no longer fit.
    private static let minWidth: CGFloat = 340.0
    private static let minHeight: CGFloat = 284.0
    /// 30 frames a second while there is something to show. In silence only a slow look for sound.
    private static let frameInterval = 1.0 / 30.0
    private static let idleInterval = 0.2

    private var panel: SignalMonitorPanel?
    private let pin: WindowPin
    private var refreshTimer: Timer?

    /// Names and readings stay out of the way until the pointer is over the window.
    private var isHovering = false
    private let fieldView = SoundFieldView()
    private let fieldButton = NSButton(frame: NSRect(x: 2, y: 1, width: 24, height: 22))
    private var showsSoundField: Bool
    var onSoundFieldChanged: (Bool) -> Void = { _ in }
    private let viewButton = NSButton(frame: NSRect(x: 2, y: 1, width: 24, height: 22))
    private var showsTopView: Bool
    var onTopViewChanged: (Bool) -> Void = { _ in }
    private var lastFrame: CFTimeInterval = 0
    private var overruns = OverrunWatch()
    private var callbacks = CallbackWatch()
    private let badge = NSButton(title: "", target: nil, action: nil)

    var stateProvider: () -> SignalMonitorState = { SignalMonitorState() }
    var onVisibilityChanged: (Bool) -> Void = { _ in }
    var onResetClipCount: () -> Void = {}
    var onShortcutToggleBypass: () -> Void = {}
    var onShortcutOpenPluginWindow: () -> Void = {}

    init(pin: WindowPin, showsSoundField: Bool = true, showsTopView: Bool = false) {
        self.pin = pin
        self.showsSoundField = showsSoundField
        self.showsTopView = showsTopView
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
        let wasVisible = isVisible
        let targetPanel = ensurePanel()
        if !wasVisible { Self.restoreFrame(of: targetPanel) }
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
        onVisibilityChanged(true)
        startTimer()
        pollAndRender()
    }

    func hide() {
        // Before it goes: a tiled window changes its frame once it or its neighbour is gone.
        if let panel, panel.isVisible { Self.saveFrame(of: panel) }
        stopTimer()
        fieldView.reset()
        overruns = OverrunWatch()
        callbacks = CallbackWatch()
        isHovering = false // No exit event arrives for a window that goes away.
        fieldView.showsNames = false
        fieldView.showsFooter = false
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

    /// Nil while the window is hidden or covered.
    var refreshInterval: TimeInterval? { refreshTimer?.timeInterval }

    private func startTimer(every interval: TimeInterval = SignalMonitorWindowController.frameInterval) {
        stopTimer()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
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
        let now = CACurrentMediaTime()
        let stale = callbacks.isStale(count: state.telemetry.callbackCount, now: now)
        let t = stale ? CallbackWatch.silenced(state.telemetry) : state.telemetry

        // Without a running chain the reason belongs on screen: empty meters are not silence.
        let showsText = isHovering || !state.isRunning
        fieldView.showsNames = isHovering
        fieldView.showsFooter = showsText
        if showsText {
            let font = SoundFieldView.footerFont
            let lines = Self.chainLines(state.chainSummary, width: fieldView.footerWidth) {
                ($0 as NSString).size(withAttributes: [.font: font]).width
            }
            fieldView.showText(chain: lines, readings: state.isRunning ? Self.readings(t) : [],
                               fullChain: state.chainSummary)
        }
        if panel?.title != state.title { panel?.title = state.title }

        let multichannel = state.isRunning && t.isDiscreteAtmos && t.isLiveMultichannel
        // After a pause the first step is an ordinary one, not the whole pause.
        let dt = max(1.0 / 120, min(1.0 / 15, now - lastFrame))
        lastFrame = now
        fieldView.update(
            isRunning: state.isRunning,
            isMultichannel: multichannel,
            roomMask: state.roomMask,
            channelRMS: t.channelRMS,
            peakL: t.outPeakL,
            peakR: t.outPeakR,
            dt: dt
        )
        if refreshTimer != nil {
            let interval = fieldView.isSettled ? Self.idleInterval : Self.frameInterval
            if refreshInterval != interval { startTimer(every: interval) }
        }

        // Read on every pass, so that a clip badge does not leave the count behind.
        let overran = overruns.isRecent(count: t.overrunCount, now: now)
        if t.clipCount > 0 {
            showBadge("Clip · \(t.clipCount)", .systemOrange, "Click to clear")
        } else if overran && state.isRunning && !stale {
            showBadge("High Load", .systemRed, "\(t.overrunCount) audio blocks took longer than their time")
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

    /// The speakers the engine feeds, or in silence those it would feed. Center Focus adds the center.
    static func roomMask(for mode: SpatialMode, hasCenter: Bool = false, hasHeights: Bool = true, engine: UInt16? = nil) -> UInt16? {
        let layout: UInt16
        switch mode {
        case .off: return nil
        case .nearfield: layout = 0b000_0011
        case .surround714: layout = hasHeights ? 0x7ff : 0x7f
        }
        if let engine, engine != 0 { return engine }
        return hasCenter ? layout | 0b000_0100 : layout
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
                     String(format: "Load %.0f%%", max(0, min(999, t.dspPeakLoadPercent))),
                     peak > 1e-5 ? String(format: "Peak %.1f dB", 20 * log10f(peak)) : "Peak -∞"]
        if let delta = t.gainDeltaDB {
            let rounded = (delta * 10).rounded() / 10
            parts.append(abs(rounded) < 0.05 ? "Delta 0.0 dB" : String(format: "Delta %+.1f dB", rounded))
        }
        return parts
    }

    /// AppKit's own autosave also stores how the window was tiled, and after a relaunch the system
    /// tiles it anew without its neighbours, over the whole screen. Only the frame is kept here.
    static func saveFrame(of window: NSWindow, in defaults: UserDefaults = .standard) {
        defaults.set(plainFrame(window.frameDescriptor), forKey: frameKey)
    }

    static func restoreFrame(of window: NSWindow, in defaults: UserDefaults = .standard) {
        guard let saved = defaults.string(forKey: frameKey) else { return }
        window.setFrame(from: plainFrame(saved))
    }

    /// The numbers of a frame descriptor, without the tiling that may follow them.
    static func plainFrame(_ descriptor: String) -> String {
        String(descriptor.prefix { $0 != "{" })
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
        newPanel.backgroundColor = SoundFieldColors.windowBackground
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self
        newPanel.collectionBehavior = [.moveToActiveSpace]
        newPanel.contentMinSize = NSSize(width: Self.minWidth, height: Self.minHeight)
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

        newPanel.setContentSize(NSSize(width: Self.minWidth, height: Self.minHeight))
        newPanel.center()
        newPanel.moveClearOfControlPanel()

        pin.install(on: newPanel)
        installTitleButtons(on: newPanel)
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
        root.onHover = { [weak self] in
            self?.isHovering = $0
            self?.pollAndRender() // In silence the next poll is a while off.
        }

        badge.target = self
        badge.action = #selector(handleResetClipCount)
        badge.isBordered = false
        badge.isHidden = true
        badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4

        fieldView.showsField = showsSoundField
        fieldView.showsTopView = showsTopView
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

    /// The view switch and the eye sit beside the pin and look like it.
    private func installTitleButtons(on window: NSWindow) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 54, height: 24))
        for (button, action) in [(viewButton, #selector(toggleTopView)), (fieldButton, #selector(toggleSoundField))] {
            button.bezelStyle = .accessoryBarAction
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.contentTintColor = .secondaryLabelColor
            button.target = self
            button.action = action
            button.autoresizingMask = [.minYMargin, .maxYMargin]
            container.addSubview(button)
        }
        fieldButton.frame.origin.x = 28
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = container
        window.addTitlebarAccessoryViewController(accessory)
        applySoundField()
        applyTopView()
    }

    @objc private func toggleTopView() {
        showsTopView.toggle()
        applyTopView()
        onTopViewChanged(showsTopView)
        pollAndRender()
    }

    private func applyTopView() {
        let title = showsTopView ? "Show Room View" : "Show Top View"
        viewButton.image = Self.symbol(showsTopView ? "circle" : "cube", title)
        viewButton.toolTip = title
        viewButton.setAccessibilityLabel(title)
        fieldView.showsTopView = showsTopView
    }

    private static func symbol(_ name: String, _ description: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        image?.isTemplate = true
        return image
    }

    @objc private func toggleSoundField() {
        showsSoundField.toggle()
        applySoundField()
        onSoundFieldChanged(showsSoundField)
    }

    private func applySoundField() {
        let title = showsSoundField ? "Hide Sound Field" : "Show Sound Field"
        fieldButton.image = Self.symbol(showsSoundField ? "eye" : "eye.slash", title)
        fieldButton.toolTip = title
        fieldView.showsField = showsSoundField
    }

    @objc private func handleResetClipCount() {
        onResetClipCount()
        pollAndRender()
    }
}
