import AppKit

@MainActor
enum MenuBarVisualState: Equatable {
    case active
    case atmosActive
    case atmosEQOnly
    case bypassed
    case standby
    case paused
    case atmosPassthrough
    case waitingForAudio
    case error

    var iconAlpha: CGFloat {
        switch self {
        case .active, .atmosActive, .atmosEQOnly:
            return 1.0
        case .bypassed, .paused, .atmosPassthrough, .standby:
            return 0.45
        case .waitingForAudio, .error:
            return 0.35
        }
    }

    var dotColor: NSColor {
        switch self {
        case .active, .atmosEQOnly:
            return .systemGreen
        case .atmosActive:
            return .systemTeal
        case .bypassed:
            return .systemOrange
        case .standby:
            return .systemBlue
        case .paused, .atmosPassthrough, .waitingForAudio:
            return .tertiaryLabelColor
        case .error:
            return .systemRed
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .active:
            return "AudioStage Active"
        case .atmosActive:
            return "AudioStage Atmos 7.1.4 Active"
        case .atmosEQOnly:
            return "AudioStage Atmos Plugin Only"
        case .bypassed:
            return "AudioStage Bypassed"
        case .standby:
            return "AudioStage Standby"
        case .paused:
            return "AudioStage Passthrough"
        case .atmosPassthrough:
            return "AudioStage Atmos Passthrough"
        case .waitingForAudio:
            return "AudioStage Waiting for Audio"
        case .error:
            return "AudioStage Error"
        }
    }
}

struct PresetItem: Equatable {
    let id: UUID
    let name: String
}

@MainActor
struct MenuBarViewModel {
    var visualState: MenuBarVisualState = .waitingForAudio
    var outputDeviceSummary: String = "Not Connected"
    var statusSummary: String = "Idle"
    /// The technical text behind a problem, shown on hover.
    var statusDetail: String? = nil
    var activeDeviceName: String? = nil
    var clipCount: UInt64 = 0
    var isBypassed: Bool = false
    var spatialMode: SpatialMode = .off
    var isWideEnvelopmentEnabled: Bool = false
    var isCenterFocusEnabled: Bool = false
    var isAtmos714Active: Bool = false
    var isLiveMultichannelActive: Bool = false
    var isAtmos714Available: Bool = false
    var musicBRIRFilename: String? = nil
    var musicBRIRDisplayName: String? = nil
    var atmosBRIRFilename: String? = nil
    var atmosBRIRDisplayName: String? = nil
    var availableBRIRPresets: [BRIRPreset] = []
    var musicBRIRRoomTail: BRIRRoomTail = .control
    var atmosBRIRRoomTail: BRIRRoomTail = .full
    var isBRIRAutoLevelEnabled: Bool = true
    var musicBRIRSupportsSurround: Bool = true
    var musicBRIRSupportsCenter: Bool = false
    var sourceMode: AudioSourceMode = .allSystemAudio
    var isExcludeCallsEnabled: Bool = true
    var selectableApps: [SelectableAppInfo] = []
    var isEnabledForDevice: Bool = false
    var isAutoSampleRateEnabled: Bool = false
    var atmosMode: AtmosMode = .eqOnly
    var atmosGainDB: Float = 0.0
    var outputGainDB: Float = 0.0
    var isAutoClipGuardEnabled: Bool = true
    var isMatchingDryLevel: Bool = false
    var canMatchDryLevel: Bool = false
    var isAutoStandbyEnabled: Bool = true
    var isSignalMonitorVisible: Bool = false
    var isLaunchAtLoginEnabled: Bool = false
    var selectedPluginName: String? = nil
    var availablePluginNames: [String] = []
    var canToggleBypass: Bool = false
    /// Set only while the Mac is held silent after a disconnect.
    var outputChoice: OutputDeviceInfo? = nil
    var canEditSound = false
    var presets: [PresetItem] = []
    var selectedPresetID: UUID? = nil
    var isPresetEdited = false
    var canToggleDeviceTakeover: Bool = false
    var canToggleSampleRate: Bool = false
    var canOpenPluginWindow: Bool = false
    var canReconnect: Bool = false
    var showPrivacySettingsAction: Bool = false
}

@MainActor
private final class MenuStatusHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let clipBadgeButton = NSButton(title: "Clip", target: nil, action: nil)
    private let dotView = NSImageView(image: NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!)
    private let subtitleLabel = NSTextField(labelWithString: "")

    var onClearClipBadge: () -> Void = {}

    init(toggle: NSView) {
        super.init(frame: .zero)

        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.allowsExpansionToolTips = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        clipBadgeButton.target = self
        clipBadgeButton.action = #selector(handleClearClip)
        clipBadgeButton.controlSize = .small
        clipBadgeButton.bezelColor = .systemOrange
        clipBadgeButton.toolTip = "Click to clear clip indicator"
        clipBadgeButton.isHidden = true
        clipBadgeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        clipBadgeButton.translatesAutoresizingMaskIntoConstraints = false

        dotView.imageScaling = .scaleProportionallyUpOrDown
        dotView.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.cell?.truncatesLastVisibleLine = true
        subtitleLabel.preferredMaxLayoutWidth = Self.statusWidth
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        toggle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toggle)
        addSubview(titleLabel)
        addSubview(clipBadgeButton)
        addSubview(dotView)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            toggle.topAnchor.constraint(equalTo: topAnchor),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor),

            titleLabel.centerYAnchor.constraint(equalTo: toggle.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: clipBadgeButton.leadingAnchor, constant: -8),

            clipBadgeButton.centerYAnchor.constraint(equalTo: toggle.centerYAnchor),
            clipBadgeButton.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -8),
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor),
            dotView.topAnchor.constraint(equalTo: subtitleLabel.topAnchor, constant: 4),
            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),

            subtitleLabel.topAnchor.constraint(equalTo: toggle.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 4),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        // Without a clip the name may run up to the switch.
        clipBadgeButton.setContentHuggingPriority(.required, for: .horizontal)
    }

    static let statusWidth = ControlPanel.width - 32 - 11

    /// The rate belongs to the status line. A long message keeps it beside the device name instead,
    /// so that it is never lost. The room is named in the Stage row, not again here.
    static func lines(device: String, status: String, room: String?) -> (title: String, status: String) {
        var status = status
        if let room, status.hasSuffix(" · \(room)") { status.removeLast(room.count + 3) }
        guard let cut = device.range(of: " · ", options: .backwards), device[cut.upperBound...].hasSuffix("Hz")
        else { return (device, status) }
        let joined = "\(status) · \(device[cut.upperBound...])"
        let width = (joined as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
        guard width <= statusWidth - 4 else { return (device, status) }
        return (String(device[..<cut.lowerBound]), joined)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, subtitle: String, detail: String?, dotColor: NSColor, hasClip: Bool) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = detail // Only what the line itself does not say.
        dotView.contentTintColor = dotColor
        clipBadgeButton.isHidden = !hasClip
    }

    @objc private func handleClearClip() {
        clipBadgeButton.isHidden = true
        onClearClipBadge()
    }
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    struct Actions {
        var onWillOpen: () -> Void = {}
        var onResetClipCount: () -> Void = {}
        var onToggleBypass: () -> Void = {}
        var onSelectSpatialMode: (SpatialMode) -> Void = { _ in }
        var onToggleWideEnvelopment: () -> Void = {}
        var onToggleCenterFocus: () -> Void = {}
        var onSelectMusicBRIR: (String?) -> Void = { _ in }
        var onSelectAtmosBRIR: (String?) -> Void = { _ in }
        var onSelectMusicBRIRRoomTail: (BRIRRoomTail) -> Void = { _ in }
        var onSelectAtmosBRIRRoomTail: (BRIRRoomTail) -> Void = { _ in }
        var onToggleBRIRAutoLevel: () -> Void = {}
        var onImportBRIR: () -> Void = {}
        var onOpenBRIRFolder: () -> Void = {}
        var onSelectAllSystemAudio: () -> Void = {}
        var onToggleExcludeCalls: () -> Void = {}
        var onSelectAtmos714: () -> Void = {}
        var onToggleAppBundleID: (String) -> Void = { _ in }
        var onPlayOnOutput: (OutputDeviceInfo) -> Void = { _ in }
        var onDidClose: () -> Void = {}
        var onSelectPreset: (UUID) -> Void = { _ in }
        var onSavePreset: () -> Void = {}
        var onSavePresetAs: () -> Void = {}
        var onRenamePreset: () -> Void = {}
        var onDeletePreset: () -> Void = {}
        var onExportPresets: () -> Void = {}
        var onImportPresets: () -> Void = {}
        var onOpenSettings: () -> Void = {}
        var onToggleDeviceTakeover: () -> Void = {}
        var onAtmosGain: (_ db: Float, _ finished: Bool) -> Void = { _, _ in }
        var onOutputGain: (_ db: Float, _ finished: Bool) -> Void = { _, _ in }
        var onMatchDryLevel: () -> Void = {}
        var onToggleSignalMonitor: () -> Void = {}
        var onOpenPluginWindow: () -> Void = {}
        var onSelectNonePlugin: () -> Void = {}
        var onSelectPluginIndex: (Int) -> Void = { _ in }
        var onOpenPrivacySettings: () -> Void = {}
        var onReconnect: () -> Void = {}
        var onQuit: () -> Void = {}
    }

    private let statusItem: NSStatusItem
    private var actions: Actions
    private var viewModel = MenuBarViewModel()
    /// Rebuilding a list under the pointer would move what the user is about to choose.
    private var openMenus = 0
    private var hasPendingRows = false

    private lazy var headerView = MenuStatusHeaderView(toggle: processingSwitch)
    private let playOnButton = NSButton(), enableButton = NSButton(title: "Enable on This Device", target: nil, action: nil)
    private let privacyButton = NSButton(title: "Open Privacy Settings", target: nil, action: nil)
    private let reconnectButton = NSButton(title: "Reconnect", target: nil, action: nil)
    private let processingSwitch = NSSwitch()
    private let sourceMenu = NSMenu(title: "Source"), presetMenu = NSMenu(title: "Headphones")
    private let stageMenu = NSMenu(title: "Stage"), pluginMenu = NSMenu(title: "Plugin")
    private lazy var sourceButton = pullDown(sourceMenu)
    private lazy var presetButton = pullDown(presetMenu)
    private lazy var stageButton = pullDown(stageMenu)
    private lazy var pluginButton = pullDown(pluginMenu)
    private let pluginWindowButton = NSButton()
    private let matchButton = NSButton(title: "Match", target: nil, action: nil)
    private lazy var outputGain = GainSlider(range: PreferencesStore.outputGainRange, label: "Output Gain", accessory: matchButton)
    private let atmosGain = GainSlider(range: PreferencesStore.atmosGainRange, label: "Atmos Gain")
    private let monitorButton = NSButton(title: "Monitor", target: nil, action: nil)
    private var problems: NSStackView?
    /// Above the window keeping its size, below the panel's own limits.
    private static let widens = NSLayoutConstraint.Priority(600)
    private lazy var panel = ControlPanel(content: buildPanel())
    /// When the panel last opened or closed, or Bypass was switched, in system uptime.
    private var lastToggle = -1.0

    var isOpen: Bool { panel.isVisible }

    init(actions: Actions) {
        self.actions = actions
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        headerView.onClearClipBadge = { [weak self] in
            self?.actions.onResetClipCount()
        }
        configureStatusButton()
        panel.onClose = { [weak self] in self?.panelDidClose() }
        panel.onCommandKey = { [weak self] key in
            guard let self else { return false }
            switch key {
            case "b" where self.viewModel.canToggleBypass: self.actions.onToggleBypass()
            case "e" where self.viewModel.canOpenPluginWindow && self.viewModel.canEditSound: self.handleOpenPluginWindow()
            case "r" where self.canReconnect: self.actions.onReconnect()
            default: return false
            }
            return true
        }
        panel.ignoresClick = { [weak self] in self?.anchor?.insetBy(dx: 0, dy: -1).contains($0) == true }
        apply(viewModel, rebuildSubmenus: true)
    }

    func apply(_ newModel: MenuBarViewModel, rebuildSubmenus: Bool = true) {
        viewModel = newModel

        if let button = statusItem.button {
            button.alphaValue = newModel.visualState.iconAlpha
            button.image?.accessibilityDescription = newModel.visualState.accessibilityDescription
        }

        // Nothing below is visible while the panel is closed.
        guard rebuildSubmenus else { return }
        guard openMenus == 0 else { hasPendingRows = true; return }
        hasPendingRows = false

        // Off means bypassed, also while nothing is running.
        let idle: [MenuBarVisualState] = [.standby, .paused, .atmosPassthrough, .waitingForAudio]
        let status = newModel.canToggleBypass && newModel.isBypassed && idle.contains(newModel.visualState)
            ? "Bypassed" : newModel.statusSummary
        let atmosRoom = newModel.isAtmos714Active && newModel.isLiveMultichannelActive
        let header = MenuStatusHeaderView.lines(
            device: newModel.outputDeviceSummary, status: status,
            room: (atmosRoom ? newModel.atmosBRIRDisplayName : newModel.musicBRIRDisplayName) ?? "Built-in")
        headerView.update(
            title: header.title,
            subtitle: header.status,
            detail: newModel.statusDetail,
            dotColor: newModel.visualState.dotColor,
            hasClip: newModel.clipCount > 0
        )

        playOnButton.title = newModel.outputChoice.map { "Play on \($0.name)" } ?? ""
        playOnButton.isHidden = newModel.outputChoice == nil
        enableButton.isHidden = newModel.isEnabledForDevice || !newModel.canToggleDeviceTakeover
        privacyButton.isHidden = !newModel.showPrivacySettingsAction
        reconnectButton.isHidden = newModel.visualState != .error || !canReconnect || newModel.showPrivacySettingsAction

        problems?.isHidden = problems?.arrangedSubviews.allSatisfy(\.isHidden) ?? true
        processingSwitch.isEnabled = newModel.canToggleBypass
        processingSwitch.state = (newModel.canToggleBypass && !newModel.isBypassed) ? .on : .off
        processingSwitch.toolTip = processingSwitch.state == .on ? "Turn off to bypass" : "Turn on to process"

        rebuildSourceSubmenu(
            sourceMode: newModel.sourceMode,
            isExcludeCallsEnabled: newModel.isExcludeCallsEnabled,
            isAtmos714Available: newModel.isAtmos714Available,
            apps: newModel.selectableApps
        )
        rebuildPresetSubmenu(newModel)
        rebuildStageSubmenu(model: newModel)
        setTitle(Self.sourceTitle(newModel), on: sourceButton)
        setTitle(Self.presetTitle(newModel), on: presetButton)
        setTitle(Self.stageTitle(newModel), on: stageButton)

        rebuildPluginSubmenu(pluginNames: newModel.availablePluginNames, selectedName: newModel.selectedPluginName)
        setTitle(newModel.selectedPluginName ?? "None", on: pluginButton)
        pluginWindowButton.isHidden = !newModel.canOpenPluginWindow

        outputGain.show(newModel.outputGainDB)
        atmosGain.show(newModel.atmosGainDB)
        atmosGain.isHidden = newModel.sourceMode != .atmos714
        matchButton.title = newModel.isMatchingDryLevel ? "Matching…" : "Match"
        matchButton.isEnabled = newModel.canMatchDryLevel && !newModel.isMatchingDryLevel
        for control in [stageButton, pluginButton, pluginWindowButton] as [NSControl] { control.isEnabled = newModel.canEditSound }
        outputGain.isEnabled = newModel.canEditSound
        atmosGain.isEnabled = newModel.canEditSound

        monitorButton.state = newModel.isSignalMonitorVisible ? .on : .off
        monitorButton.setAccessibilityValue(newModel.isSignalMonitorVisible ? "Open" : "Closed")
        if panel.isVisible { panel.fit() }
    }

    static func sourceTitle(_ model: MenuBarViewModel) -> String {
        switch model.sourceMode {
        case .allSystemAudio: return "All System Audio"
        case .atmos714: return "Atmos 7.1.4"
        case .selectedApps:
            let names = model.selectableApps.filter(\.isSelected).map(\.displayName)
            return names.count > 1 ? "\(names.count) Apps" : names.first ?? "Selected Apps"
        }
    }

    static func presetTitle(_ model: MenuBarViewModel) -> String {
        let name = model.presets.first { $0.id == model.selectedPresetID }?.name ?? "No Preset"
        return model.isPresetEdited ? "\(name) · Edited" : name
    }

    /// In Atmos mode two rooms exist. Name the one being heard.
    static func stageTitle(_ model: MenuBarViewModel) -> String {
        let atmos = model.isAtmos714Active && model.isLiveMultichannelActive
        let room = atmos ? model.atmosBRIRDisplayName ?? "Built-in"
            : model.spatialMode == .off ? "Off" : model.musicBRIRDisplayName ?? "Built-in"
        guard model.isAtmos714Active else { return room }
        return "\(atmos ? "Atmos" : "Stereo") · \(room)"
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) { openMenus += 1 }

    func menuDidClose(_ menu: NSMenu) {
        openMenus = max(0, openMenus - 1)
        // The chosen item still has to deliver its action, so keep it alive until then.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.openMenus == 0, self.hasPendingRows, self.panel.isVisible else { return }
                self.apply(self.viewModel)
            }
        }
    }

    private func panelDidClose() {
        openMenus = 0
        lastToggle = ProcessInfo.processInfo.systemUptime
        statusItem.expandedInterfaceSession?.cancel()
        actions.onDidClose()
    }

    // MARK: - Private Setup

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        let icon = makeThreeBarEQIcon()
        button.image = icon
        button.imagePosition = .imageOnly
        button.title = ""
        button.target = self
        button.action = #selector(handleStatusBarButtonClick)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.expandedInterfaceDelegate = self
    }

    /// Custom minimal 3-bar rounded equalizer template icon.
    private func makeThreeBarEQIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            let barW: CGFloat = rect.width * 0.145
            let gap: CGFloat = rect.width * 0.12
            let totalW = barW * 3 + gap * 2
            let startX = rect.midX - totalW / 2
            let heights: [CGFloat] = [0.46, 0.78, 0.58]

            for (index, ratio) in heights.enumerated() {
                let h = rect.height * ratio
                let x = startX + CGFloat(index) * (barW + gap)
                let y = rect.midY - h / 2
                let barRect = NSRect(x: x, y: y, width: barW, height: h)
                NSBezierPath(roundedRect: barRect, xRadius: barW / 2, yRadius: barW / 2).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "AudioStage"
        return image
    }

    private func pullDown(_ menu: NSMenu) -> NSPopUpButton {
        menu.autoenablesItems = false
        menu.delegate = self
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.setAccessibilityLabel(menu.title)
        button.allowsExpansionToolTips = true // Only for a name that is cut short.
        button.menu = menu
        (button.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        (button.cell as? NSPopUpButtonCell)?.altersStateOfSelectedItem = false
        return button
    }

    /// A pull-down button shows its first item as the title and leaves it out of the list.
    private func setTitle(_ title: String, on button: NSPopUpButton) {
        button.menu?.insertItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""), at: 0)
        button.synchronizeTitleAndSelectedItem()
    }

    private func buildPanel() -> NSView {
        func wire(_ button: NSButton, _ action: Selector, key: String = "") {
            button.target = self
            button.action = action
            button.keyEquivalent = key
            if !key.isEmpty { button.keyEquivalentModifierMask = .command }
        }
        wire(playOnButton, #selector(handlePlayOnOutput))
        wire(enableButton, #selector(handleToggleDeviceTakeover))
        wire(privacyButton, #selector(handleOpenPrivacySettings))
        wire(reconnectButton, #selector(handleReconnect))
        wire(matchButton, #selector(handleMatchDryLevel))
        matchButton.controlSize = .small
        matchButton.toolTip = "Match Bypass Loudness"
        matchButton.setAccessibilityLabel("Match Bypass Loudness")
        wire(monitorButton, #selector(handleToggleSignalMonitor), key: "m")
        monitorButton.setButtonType(.pushOnPushOff)
        let settings = NSButton(title: "Settings", target: nil, action: nil)
        wire(settings, #selector(handleOpenSettings), key: ",")
        let quit = NSButton(title: "Quit", target: nil, action: nil)
        wire(quit, #selector(handleQuit), key: "q")

        processingSwitch.target = self
        processingSwitch.action = #selector(handleToggleBypass)
        processingSwitch.setAccessibilityLabel("AudioStage processing")
        wire(pluginWindowButton, #selector(handleOpenPluginWindow))
        pluginWindowButton.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        pluginWindowButton.imagePosition = .imageOnly
        pluginWindowButton.bezelStyle = .accessoryBarAction
        pluginWindowButton.controlSize = .small
        pluginWindowButton.showsBorderOnlyWhileMouseInside = true
        pluginWindowButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        pluginWindowButton.toolTip = "Open Plugin Window (⌘E)"
        pluginWindowButton.setAccessibilityLabel("Open Plugin Window")
        outputGain.onChange = { [weak self] in self?.actions.onOutputGain($0, $1) }
        atmosGain.onChange = { [weak self] in self?.actions.onAtmosGain($0, $1) }

        func stack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = spacing
            stack.detachesHiddenViews = true
            for view in views {
                view.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
                view.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
            }
            return stack
        }
        func line() -> NSBox {
            let line = NSBox()
            line.boxType = .separator
            return line
        }

        // A long value widens the panel up to its limit and is cut short only beyond that.
        let choices = [sourceButton, presetButton, stageButton, pluginButton]
        for control in choices {
            control.setContentHuggingPriority(.init(1), for: .horizontal)
            control.setContentCompressionResistancePriority(Self.widens, for: .horizontal)
        }
        var labels: [NSView] = [sourceMenu, presetMenu, stageMenu, pluginMenu].map { NSTextField(labelWithString: $0.title) }
        let pluginLabel = NSStackView(views: [labels[3], pluginWindowButton])
        pluginLabel.spacing = 4
        labels[3] = pluginLabel
        let rows = NSGridView(views: zip(labels, choices).map { [$0, $1] })
        rows.yPlacement = .center
        rows.rowSpacing = 8
        rows.columnSpacing = 10
        rows.column(at: 1).xPlacement = .fill

        let footer = NSStackView()
        footer.setViews([monitorButton], in: .leading)
        footer.setViews([settings], in: .center)
        footer.setViews([quit], in: .trailing)

        let problems = stack([playOnButton, enableButton, privacyButton, reconnectButton], spacing: 6)
        let gains = stack([outputGain, atmosGain], spacing: 8)
        let root = stack([headerView, problems, line(), rows, line(), gains, line(), footer], spacing: 12)
        root.edgeInsets = NSEdgeInsets(top: 16, left: 0, bottom: 12, right: 0)
        for constraint in root.constraints where (constraint.firstItem as? NSView)?.superview === root {
            if constraint.firstAttribute == .leading { constraint.constant = 16 }
            if constraint.firstAttribute == .trailing { constraint.constant = -16 }
        }
        self.problems = problems
        return root
    }

    private var anchor: NSRect? {
        // The item's whole place in the menu bar, a little wider than its button.
        statusItem.button?.window?.frame
    }

    private var canReconnect: Bool { viewModel.canReconnect && viewModel.outputChoice == nil }

    private func rebuildPresetSubmenu(_ model: MenuBarViewModel) {
        presetMenu.removeAllItems()
        let selected = model.presets.first { $0.id == model.selectedPresetID }

        for preset in model.presets {
            let item = NSMenuItem(title: preset.name, action: #selector(handleSelectPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.id
            item.state = preset.id == selected?.id ? .on : .off
            item.isEnabled = model.canEditSound
            presetMenu.addItem(item)
        }
        if !model.presets.isEmpty { presetMenu.addItem(.separator()) }

        func add(_ title: String, _ action: Selector, enabled: Bool) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            presetMenu.addItem(item)
        }
        if selected != nil {
            add("Save Changes", #selector(handleSavePreset), enabled: model.canEditSound && model.isPresetEdited)
        }
        add("Save as New Preset…", #selector(handleSavePresetAs), enabled: model.canEditSound)
        if selected != nil {
            add("Rename…", #selector(handleRenamePreset), enabled: model.canEditSound)
            add("Delete…", #selector(handleDeletePreset), enabled: model.canEditSound)
        }
        presetMenu.addItem(.separator())
        // The library belongs to no device, so a new Mac can import before anything is enabled.
        add("Export Presets…", #selector(handleExportPresets), enabled: !model.presets.isEmpty)
        add("Import Presets…", #selector(handleImportPresets), enabled: true)
    }

    private func rebuildSourceSubmenu(
        sourceMode: AudioSourceMode,
        isExcludeCallsEnabled: Bool,
        isAtmos714Available: Bool,
        apps: [SelectableAppInfo]
    ) {
        sourceMenu.removeAllItems()

        sourceMenu.addItem(NSMenuItem.sectionHeader(title: "Stereo Capture"))

        let allItem = NSMenuItem(
            title: "All System Audio",
            action: #selector(handleSelectAllSystemAudio),
            keyEquivalent: ""
        )
        allItem.target = self
        allItem.state = (sourceMode == .allSystemAudio) ? .on : .off
        sourceMenu.addItem(allItem)

        let excludeCallsItem = NSMenuItem(
            title: "Exclude Calls",
            action: #selector(handleToggleExcludeCalls),
            keyEquivalent: ""
        )
        excludeCallsItem.target = self
        let isAllSystem = (sourceMode == .allSystemAudio)
        excludeCallsItem.isEnabled = isAllSystem
        excludeCallsItem.state = (isAllSystem && isExcludeCallsEnabled) ? .on : .off
        sourceMenu.addItem(excludeCallsItem)
        sourceMenu.addItem(.separator())

        if apps.isEmpty {
            let emptyItem = NSMenuItem(title: "No Active Audio Apps", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            sourceMenu.addItem(emptyItem)
        } else {
            for app in apps {
                let title = app.isPlayingAudio ? "\(app.displayName) · Playing" : app.displayName
                let item = NSMenuItem(
                    title: title,
                    action: #selector(handleToggleAppSource(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = app.bundleID
                item.state = (sourceMode == .selectedApps && app.isSelected) ? .on : .off
                sourceMenu.addItem(item)
            }
        }

        if isAtmos714Available {
            sourceMenu.addItem(.separator())
            sourceMenu.addItem(NSMenuItem.sectionHeader(title: "Multichannel"))

            let atmosItem = NSMenuItem(
                title: "Atmos 7.1.4",
                action: #selector(handleSelectAtmos714),
                keyEquivalent: ""
            )
            atmosItem.target = self
            atmosItem.state = (sourceMode == .atmos714) ? .on : .off
            sourceMenu.addItem(atmosItem)
        }
    }

    private func rebuildStageSubmenu(model: MenuBarViewModel) {
        stageMenu.removeAllItems()

        let layoutSubmenu = NSMenu(title: "Layout")
        layoutSubmenu.autoenablesItems = false
        for mode in SpatialMode.allCases {
            let item = NSMenuItem(
                title: mode.menuTitle,
                action: #selector(handleSelectSpatialMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = Int(mode.rawIndex)
            let blockedBy4chBRIR = !model.musicBRIRSupportsSurround && mode.usesSurroundHRTF
            item.isEnabled = !blockedBy4chBRIR
            item.state = (mode == model.spatialMode) ? .on : .off
            layoutSubmenu.addItem(item)
        }
        layoutSubmenu.addItem(.separator())
        let wideItem = NSMenuItem(
            title: "Wide Envelopment",
            action: #selector(handleToggleWideEnvelopment),
            keyEquivalent: ""
        )
        wideItem.target = self
        let surroundActive = model.musicBRIRSupportsSurround && model.spatialMode.usesSurroundHRTF
        wideItem.isEnabled = surroundActive
        wideItem.state = (surroundActive && model.isWideEnvelopmentEnabled) ? .on : .off
        layoutSubmenu.addItem(wideItem)

        let layoutParent = NSMenuItem(
            title: "Layout · \(model.spatialMode.menuTitle)",
            action: nil,
            keyEquivalent: ""
        )
        layoutParent.submenu = layoutSubmenu

        let musicEngineSubmenu = NSMenu(title: "Engine")
        musicEngineSubmenu.autoenablesItems = false
        populateBRIREngineMenu(
            musicEngineSubmenu,
            activeFilename: model.musicBRIRFilename,
            presets: model.availableBRIRPresets,
            builtInAction: #selector(handleSelectBuiltInMusicBRIR),
            presetAction: #selector(handleSelectPresetMusicBRIR(_:))
        )
        let musicEngineParent = NSMenuItem(
            title: "Engine · \(model.musicBRIRDisplayName ?? "Built-in")",
            action: nil,
            keyEquivalent: ""
        )
        musicEngineParent.submenu = musicEngineSubmenu

        let musicTailSubmenu = NSMenu(title: "Room Tail")
        musicTailSubmenu.autoenablesItems = false
        let musicTailEnabled = (model.musicBRIRFilename != nil)
        for tail in BRIRRoomTail.allCases {
            let item = NSMenuItem(
                title: tail.menuTitle,
                action: #selector(handleSelectMusicBRIRRoomTail(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = tail.rawIndex
            item.isEnabled = musicTailEnabled
            item.state = (tail == model.musicBRIRRoomTail) ? .on : .off
            musicTailSubmenu.addItem(item)
        }
        let musicTailParent = NSMenuItem(
            title: "Room Tail · \(model.musicBRIRRoomTail.shortTitle)",
            action: nil,
            keyEquivalent: ""
        )
        musicTailParent.isEnabled = musicTailEnabled
        musicTailParent.submenu = musicTailSubmenu

        let centerFocusItem = NSMenuItem(
            title: "Center Focus",
            action: #selector(handleToggleCenterFocus),
            keyEquivalent: ""
        )
        centerFocusItem.target = self
        let centerFocusAvailable = (model.musicBRIRFilename != nil)
            && model.musicBRIRSupportsCenter
            && (model.spatialMode != .off)
        centerFocusItem.isEnabled = centerFocusAvailable
        centerFocusItem.state = (centerFocusAvailable && model.isCenterFocusEnabled) ? .on : .off

        if model.isAtmos714Active {
            let stereoHeader = model.isLiveMultichannelActive ? "Stereo" : "Stereo · Active"
            stageMenu.addItem(NSMenuItem.sectionHeader(title: stereoHeader))
            stageMenu.addItem(layoutParent)
            stageMenu.addItem(musicEngineParent)
            stageMenu.addItem(musicTailParent)
            stageMenu.addItem(centerFocusItem)

            stageMenu.addItem(.separator())

            let atmosHeader = model.isLiveMultichannelActive ? "Atmos 7.1.4 · Active" : "Atmos 7.1.4"
            stageMenu.addItem(NSMenuItem.sectionHeader(title: atmosHeader))

            let atmosEngineSubmenu = NSMenu(title: "Engine")
            atmosEngineSubmenu.autoenablesItems = false
            populateBRIREngineMenu(
                atmosEngineSubmenu,
                activeFilename: model.atmosBRIRFilename,
                presets: model.availableBRIRPresets,
                builtInAction: #selector(handleSelectBuiltInAtmosBRIR),
                presetAction: #selector(handleSelectPresetAtmosBRIR(_:))
            )
            let atmosEngineParent = NSMenuItem(
                title: "Engine · \(model.atmosBRIRDisplayName ?? "Built-in")",
                action: nil,
                keyEquivalent: ""
            )
            atmosEngineParent.submenu = atmosEngineSubmenu
            stageMenu.addItem(atmosEngineParent)

            let atmosTailSubmenu = NSMenu(title: "Room Tail")
            atmosTailSubmenu.autoenablesItems = false
            let atmosTailEnabled = (model.atmosBRIRFilename != nil)
            for tail in BRIRRoomTail.allCases {
                let item = NSMenuItem(
                    title: tail.menuTitle,
                    action: #selector(handleSelectAtmosBRIRRoomTail(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = tail.rawIndex
                item.isEnabled = atmosTailEnabled
                item.state = (tail == model.atmosBRIRRoomTail) ? .on : .off
                atmosTailSubmenu.addItem(item)
            }
            let atmosTailParent = NSMenuItem(
                title: "Room Tail · \(model.atmosBRIRRoomTail.shortTitle)",
                action: nil,
                keyEquivalent: ""
            )
            atmosTailParent.isEnabled = atmosTailEnabled
            atmosTailParent.submenu = atmosTailSubmenu
            stageMenu.addItem(atmosTailParent)
        } else {
            stageMenu.addItem(layoutParent)
            stageMenu.addItem(musicEngineParent)
            stageMenu.addItem(musicTailParent)
            stageMenu.addItem(centerFocusItem)
        }

        stageMenu.addItem(.separator())

        let brirAutoLevelItem = NSMenuItem(
            title: "BRIR Auto Level",
            action: #selector(handleToggleBRIRAutoLevel),
            keyEquivalent: ""
        )
        brirAutoLevelItem.target = self
        brirAutoLevelItem.isEnabled = true
        brirAutoLevelItem.state = model.isBRIRAutoLevelEnabled ? .on : .off
        stageMenu.addItem(brirAutoLevelItem)

        stageMenu.addItem(.separator())

        let importItem = NSMenuItem(
            title: "Import BRIR...",
            action: #selector(handleImportBRIR),
            keyEquivalent: ""
        )
        importItem.target = self
        stageMenu.addItem(importItem)

        let openFolderItem = NSMenuItem(
            title: "Open BRIR Folder",
            action: #selector(handleOpenBRIRFolder),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        stageMenu.addItem(openFolderItem)
    }

    private func populateBRIREngineMenu(
        _ targetMenu: NSMenu,
        activeFilename: String?,
        presets: [BRIRPreset],
        builtInAction: Selector,
        presetAction: Selector
    ) {
        let builtInItem = NSMenuItem(
            title: "Built-in",
            action: builtInAction,
            keyEquivalent: ""
        )
        builtInItem.target = self
        builtInItem.state = (activeFilename == nil) ? .on : .off
        targetMenu.addItem(builtInItem)

        let standardPresets = presets.filter { $0.category == .preset }
        let personalPresets = presets.filter { $0.category == .personal }

        targetMenu.addItem(.separator())
        targetMenu.addItem(NSMenuItem.sectionHeader(title: "BRIR Presets"))
        if standardPresets.isEmpty {
            let emptyItem = NSMenuItem(title: "No BRIR Presets", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            targetMenu.addItem(emptyItem)
        } else {
            for preset in standardPresets {
                let item = NSMenuItem(
                    title: preset.menuTitle,
                    action: presetAction,
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = preset.filename
                item.state = (activeFilename == preset.filename) ? .on : .off
                targetMenu.addItem(item)
            }
        }

        targetMenu.addItem(.separator())
        targetMenu.addItem(NSMenuItem.sectionHeader(title: "BRIR Personal"))
        if personalPresets.isEmpty {
            let emptyItem = NSMenuItem(title: "No Personal BRIRs", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            targetMenu.addItem(emptyItem)
        } else {
            for preset in personalPresets {
                let item = NSMenuItem(
                    title: preset.menuTitle,
                    action: presetAction,
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = preset.filename
                item.state = (activeFilename == preset.filename) ? .on : .off
                targetMenu.addItem(item)
            }
        }
    }

    private func rebuildPluginSubmenu(pluginNames: [String], selectedName: String?) {
        pluginMenu.removeAllItems()

        let noneItem = NSMenuItem(
            title: "None",
            action: #selector(handleSelectNonePlugin),
            keyEquivalent: ""
        )
        noneItem.target = self
        noneItem.state = (selectedName == nil) ? .on : .off
        pluginMenu.addItem(noneItem)

        guard !pluginNames.isEmpty else { return }
        pluginMenu.addItem(.separator())

        for (index, name) in pluginNames.enumerated() {
            let item = NSMenuItem(title: name, action: #selector(handleSelectPlugin(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = (name == selectedName) ? .on : .off
            pluginMenu.addItem(item)
        }
    }

    // MARK: - Actions

    @objc private func handleStatusBarButtonClick() {
        let currentEvent = NSApp.currentEvent
        let isOptionHeld = NSEvent.modifierFlags.contains(.option)
            || (currentEvent?.modifierFlags.contains(.option) == true)
        let isRightClick = (currentEvent?.type == .rightMouseUp || currentEvent?.type == .rightMouseDown)

        if (isOptionHeld || isRightClick) && viewModel.canToggleBypass {
            lastToggle = ProcessInfo.processInfo.systemUptime
            statusItem.expandedInterfaceSession?.cancel()
            actions.onToggleBypass()
            return
        }

        // The system's session may already have answered this very click.
        guard !justToggled else { return }
        if panel.isVisible { panel.dismiss() } else { openPanel() }
    }

    private var justToggled: Bool { ProcessInfo.processInfo.systemUptime - lastToggle < 0.6 }

    private func openPanel() {
        guard !panel.isVisible, let anchor else { return }
        lastToggle = ProcessInfo.processInfo.systemUptime
        actions.onWillOpen()
        panel.open(below: anchor, on: statusItem.button?.window?.screen)
    }

    @objc private func handleSelectPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        actions.onSelectPreset(id)
    }

    @objc private func handleSavePreset() { actions.onSavePreset() }
    @objc private func handleSavePresetAs() { actions.onSavePresetAs() }
    @objc private func handleRenamePreset() { actions.onRenamePreset() }
    @objc private func handleDeletePreset() { actions.onDeletePreset() }
    @objc private func handleExportPresets() { panel.dismiss(); actions.onExportPresets() }
    @objc private func handleImportPresets() { panel.dismiss(); actions.onImportPresets() }
    @objc private func handleOpenSettings() { openBesidePanel(actions.onOpenSettings) }

    /// The panel stays for the next choice, and takes the keyboard back for its shortcuts and Esc.
    private func openBesidePanel(_ open: () -> Void) {
        open()
        if panel.isVisible { panel.makeKey() }
    }

    @objc private func handleToggleBypass() {
        actions.onToggleBypass()
    }

    @objc private func handleSelectSpatialMode(_ sender: NSMenuItem) {
        let selected: SpatialMode
        switch sender.tag {
        case 1: selected = .nearfield
        case 2: selected = .surround4
        case 3: selected = .surround6
        default: selected = .off
        }
        actions.onSelectSpatialMode(selected)
    }

    @objc private func handleToggleWideEnvelopment() {
        actions.onToggleWideEnvelopment()
    }

    @objc private func handleToggleCenterFocus() {
        actions.onToggleCenterFocus()
    }

    @objc private func handleSelectBuiltInMusicBRIR() {
        actions.onSelectMusicBRIR(nil)
    }

    @objc private func handleSelectPresetMusicBRIR(_ sender: NSMenuItem) {
        guard let filename = sender.representedObject as? String else { return }
        actions.onSelectMusicBRIR(filename)
    }

    @objc private func handleSelectBuiltInAtmosBRIR() {
        actions.onSelectAtmosBRIR(nil)
    }

    @objc private func handleSelectPresetAtmosBRIR(_ sender: NSMenuItem) {
        guard let filename = sender.representedObject as? String else { return }
        actions.onSelectAtmosBRIR(filename)
    }

    @objc private func handleSelectMusicBRIRRoomTail(_ sender: NSMenuItem) {
        actions.onSelectMusicBRIRRoomTail(BRIRRoomTail(rawIndex: sender.tag))
    }

    @objc private func handleSelectAtmosBRIRRoomTail(_ sender: NSMenuItem) {
        actions.onSelectAtmosBRIRRoomTail(BRIRRoomTail(rawIndex: sender.tag))
    }

    @objc private func handleToggleBRIRAutoLevel() {
        actions.onToggleBRIRAutoLevel()
    }

    @objc private func handleImportBRIR() {
        panel.dismiss()
        actions.onImportBRIR()
    }

    @objc private func handleOpenBRIRFolder() {
        panel.dismiss()
        actions.onOpenBRIRFolder()
    }

    @objc private func handleSelectAllSystemAudio() {
        actions.onSelectAllSystemAudio()
    }

    @objc private func handleToggleExcludeCalls() {
        actions.onToggleExcludeCalls()
    }

    @objc private func handleSelectAtmos714() {
        actions.onSelectAtmos714()
    }

    @objc private func handleToggleAppSource(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        actions.onToggleAppBundleID(bundleID)
    }

    @objc private func handlePlayOnOutput() {
        guard let choice = viewModel.outputChoice else { return }
        actions.onPlayOnOutput(choice)
    }

    @objc private func handleToggleDeviceTakeover() {
        actions.onToggleDeviceTakeover()
    }

    @objc private func handleMatchDryLevel() {
        actions.onMatchDryLevel()
    }

    @objc private func handleToggleSignalMonitor() {
        openBesidePanel(actions.onToggleSignalMonitor)
    }

    @objc private func handleOpenPluginWindow() {
        guard viewModel.canOpenPluginWindow else { return }
        openBesidePanel(actions.onOpenPluginWindow)
    }

    @objc private func handleSelectNonePlugin() {
        actions.onSelectNonePlugin()
    }

    @objc private func handleSelectPlugin(_ sender: NSMenuItem) {
        actions.onSelectPluginIndex(sender.tag)
    }

    @objc private func handleOpenPrivacySettings() {
        actions.onOpenPrivacySettings()
    }

    @objc private func handleReconnect() {
        guard canReconnect else { return }
        actions.onReconnect()
    }

    @objc private func handleQuit() {
        actions.onQuit()
    }
}

/// Lets the system mark the status item while the panel is open and close the panel when the user
/// moves on to another item.
extension StatusBarController: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        if panel.isVisible { return }
        // The right button and Option-click switch Bypass instead.
        guard !justToggled, NSEvent.pressedMouseButtons & 2 == 0, !NSEvent.modifierFlags.contains(.option) else {
            expandedInterfaceSession.cancel()
            return
        }
        openPanel()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) { panel.dismiss() }
}
