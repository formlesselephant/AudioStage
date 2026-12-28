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
    private let dotView = NSView()
    private let subtitleLabel = NSTextField(labelWithString: "")

    var onClearClipBadge: () -> Void = {}

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width]

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        clipBadgeButton.target = self
        clipBadgeButton.action = #selector(handleClearClip)
        clipBadgeButton.isBordered = false
        clipBadgeButton.font = .systemFont(ofSize: 9.5, weight: .semibold)
        clipBadgeButton.contentTintColor = .systemOrange
        clipBadgeButton.wantsLayer = true
        clipBadgeButton.layer?.cornerRadius = 4
        clipBadgeButton.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.18).cgColor
        clipBadgeButton.toolTip = "Click to clear clip indicator"
        clipBadgeButton.isHidden = true
        clipBadgeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        clipBadgeButton.translatesAutoresizingMaskIntoConstraints = false

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 3.5
        dotView.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.cell?.truncatesLastVisibleLine = true
        subtitleLabel.preferredMaxLayoutWidth = ControlPanel.width - 48
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(clipBadgeButton)
        addSubview(dotView)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: clipBadgeButton.leadingAnchor, constant: -8),

            clipBadgeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            clipBadgeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            clipBadgeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            clipBadgeButton.heightAnchor.constraint(equalToConstant: 16),

            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            dotView.topAnchor.constraint(equalTo: subtitleLabel.topAnchor, constant: 4),
            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, subtitle: String, detail: String?, dotColor: NSColor, hasClip: Bool) {
        titleLabel.stringValue = title
        titleLabel.toolTip = title
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = detail ?? subtitle
        dotView.layer?.backgroundColor = dotColor.cgColor
        clipBadgeButton.isHidden = !hasClip
    }

    @objc private func handleClearClip() {
        clipBadgeButton.isHidden = true
        onClearClipBadge()
    }
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    static let labelWidth: CGFloat = 86, controlWidth: CGFloat = ControlPanel.width - labelWidth - 42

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

    private let headerView = MenuStatusHeaderView(frame: .zero)
    private let playOnButton = NSButton(title: "", target: nil, action: nil)
    private let enableButton = NSButton(title: "Enable on This Device", target: nil, action: nil)
    private let privacyButton = NSButton(title: "Open Privacy Settings", target: nil, action: nil)
    private let reconnectButton = NSButton(title: "Reconnect", target: nil, action: nil)
    private let bypassSwitch = NSSwitch()
    private let sourceMenu = NSMenu(title: "Source"), presetMenu = NSMenu(title: "Headphones")
    private let stageMenu = NSMenu(title: "Stage"), pluginMenu = NSMenu(title: "Plugin")
    private lazy var sourceButton = pullDown(sourceMenu)
    private lazy var presetButton = pullDown(presetMenu)
    private lazy var stageButton = pullDown(stageMenu)
    private let pluginButton = NSComboButton()
    private let outputGain = GainSlider(range: PreferencesStore.outputGainRange, label: "Output Gain")
    private let atmosGain = GainSlider(range: PreferencesStore.atmosGainRange, label: "Atmos Gain")
    private let matchButton = NSButton(title: "Match Bypass Loudness", target: nil, action: nil)
    private let monitorButton = NSButton(title: "Signal Monitor", target: nil, action: nil)
    private var atmosGainRow: NSGridRow?
    private var problems: NSStackView?
    private lazy var panel = ControlPanel(content: buildPanel())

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
            let baseTooltip = "\(newModel.outputDeviceSummary) — \(newModel.statusSummary)"
            button.toolTip = newModel.canToggleBypass
                ? "\(baseTooltip)\nRight-click to toggle Bypass"
                : baseTooltip
            button.image?.accessibilityDescription = newModel.visualState.accessibilityDescription
        }

        // Nothing below is visible while the panel is closed.
        guard rebuildSubmenus else { return }
        guard openMenus == 0 else { hasPendingRows = true; return }
        hasPendingRows = false

        headerView.update(
            title: newModel.outputDeviceSummary,
            subtitle: newModel.statusSummary,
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
        bypassSwitch.isEnabled = newModel.canToggleBypass
        bypassSwitch.state = (newModel.canToggleBypass && newModel.isBypassed) ? .on : .off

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
        pluginButton.title = newModel.selectedPluginName ?? "None"
        pluginButton.toolTip = newModel.canOpenPluginWindow ? "Open \(newModel.selectedPluginName ?? "Plugin")" : "Choose a Plugin"

        outputGain.show(newModel.outputGainDB)
        atmosGain.show(newModel.atmosGainDB)
        atmosGainRow?.isHidden = newModel.sourceMode != .atmos714
        matchButton.title = newModel.isMatchingDryLevel ? "Matching…" : "Match Bypass Loudness"
        matchButton.isEnabled = newModel.canMatchDryLevel && !newModel.isMatchingDryLevel
        for control in [stageButton, pluginButton] as [NSControl] { control.isEnabled = newModel.canEditSound }
        outputGain.isEnabled = newModel.canEditSound
        atmosGain.isEnabled = newModel.canEditSound

        monitorButton.state = newModel.isSignalMonitorVisible ? .on : .off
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
        statusItem.button?.highlight(false)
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
        button.menu = menu
        (button.cell as? NSPopUpButtonCell)?.altersStateOfSelectedItem = false
        button.cell?.lineBreakMode = .byTruncatingTail
        return button
    }

    /// A pull-down button shows its first item as the title and leaves it out of the list.
    private func setTitle(_ title: String, on button: NSPopUpButton) {
        button.menu?.insertItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""), at: 0)
        button.synchronizeTitleAndSelectedItem()
        button.toolTip = title
    }

    private func buildPanel() -> NSView {
        func wire(_ button: NSButton, _ action: Selector, key: String = "") {
            button.target = self
            button.action = action
            button.bezelStyle = .push
            button.keyEquivalent = key
            if !key.isEmpty { button.keyEquivalentModifierMask = .command }
        }
        wire(playOnButton, #selector(handlePlayOnOutput))
        wire(enableButton, #selector(handleToggleDeviceTakeover))
        wire(privacyButton, #selector(handleOpenPrivacySettings))
        wire(reconnectButton, #selector(handleReconnect))
        wire(matchButton, #selector(handleMatchDryLevel))
        matchButton.controlSize = .small
        matchButton.toolTip = "Adjusts Output Gain while music plays, so Bypass sounds equally loud"
        monitorButton.setButtonType(.pushOnPushOff)
        wire(monitorButton, #selector(handleToggleSignalMonitor), key: "m")
        let settings = NSButton(title: "Settings…", target: nil, action: nil)
        wire(settings, #selector(handleOpenSettings), key: ",")
        let quit = NSButton(title: "Quit", target: nil, action: nil)
        wire(quit, #selector(handleQuit), key: "q")

        bypassSwitch.controlSize = .small
        bypassSwitch.target = self
        bypassSwitch.action = #selector(handleToggleBypass)
        bypassSwitch.setAccessibilityLabel("Bypass")
        pluginMenu.autoenablesItems = false
        pluginMenu.delegate = self
        pluginButton.style = .split
        pluginButton.menu = pluginMenu
        pluginButton.target = self
        pluginButton.action = #selector(handleOpenPluginWindow)
        pluginButton.cell?.lineBreakMode = .byTruncatingTail
        outputGain.onChange = { [weak self] in self?.actions.onOutputGain($0, $1) }
        atmosGain.onChange = { [weak self] in self?.actions.onAtmosGain($0, $1) }

        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.textColor = .secondaryLabelColor
            return label
        }
        let empty = NSGridCell.emptyContentView
        let grid = NSGridView(views: [
            [label("Bypass"), bypassSwitch],
            [label("Source"), sourceButton],
            [label("Headphones"), presetButton],
            [label("Stage"), stageButton],
            [label("Plugin"), pluginButton],
            [label("Output Gain"), outputGain],
            [empty, matchButton],
            [label("Atmos Gain"), atmosGain]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.rowAlignment = .none
        grid.yPlacement = .center
        grid.column(at: 0).width = Self.labelWidth
        grid.column(at: 1).width = Self.controlWidth
        for control in [sourceButton, presetButton, stageButton, pluginButton, outputGain, atmosGain] as [NSView] {
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            grid.cell(for: control)?.xPlacement = .fill
        }
        atmosGainRow = grid.cell(for: atmosGain)?.row

        let problems = NSStackView(views: [playOnButton, enableButton, privacyButton, reconnectButton])
        let footer = NSStackView(views: [monitorButton, NSView(), settings, quit])
        footer.distribution = .fill
        func line() -> NSBox { let box = NSBox(); box.boxType = .separator; return box }
        problems.orientation = .vertical
        problems.spacing = 6
        problems.detachesHiddenViews = true
        let root = NSStackView(views: [headerView, problems, line(), grid, line(), footer])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 14, right: 0)
        root.detachesHiddenViews = true
        for view in root.arrangedSubviews {
            let inset: CGFloat = view === headerView ? 0 : 16
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset).isActive = true
        }
        for button in problems.arrangedSubviews {
            button.widthAnchor.constraint(equalTo: problems.widthAnchor).isActive = true
        }
        self.problems = problems
        return root
    }

    private var anchor: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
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

        if isOptionHeld || isRightClick {
            if viewModel.canToggleBypass {
                actions.onToggleBypass()
                statusItem.button?.highlight(false)
                return
            }
        }

        guard !panel.isVisible else { panel.dismiss(); return }
        guard let anchor else { return }
        actions.onWillOpen()
        panel.open(below: anchor, on: statusItem.button?.window?.screen)
        // The button clears its own highlight when the click ends.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.statusItem.button?.highlight(true)
        }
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
        guard viewModel.canOpenPluginWindow else {
            pluginMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: pluginButton.bounds.maxY + 4), in: pluginButton)
            return
        }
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
