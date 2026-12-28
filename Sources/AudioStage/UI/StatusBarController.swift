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
    var atmosGain: AtmosGainPreset = .zero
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
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(clipBadgeButton)
        addSubview(dotView)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: clipBadgeButton.leadingAnchor, constant: -8),

            clipBadgeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            clipBadgeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            clipBadgeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            clipBadgeButton.heightAnchor.constraint(equalToConstant: 16),

            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            dotView.centerYAnchor.constraint(equalTo: subtitleLabel.centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, subtitle: String, dotColor: NSColor, hasClip: Bool) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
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
    struct Actions {
        var onMenuWillOpen: () -> Void = {}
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
        var onMenuDidClose: () -> Void = {}
        var onSelectPreset: (UUID) -> Void = { _ in }
        var onSavePreset: () -> Void = {}
        var onSavePresetAs: () -> Void = {}
        var onRenamePreset: () -> Void = {}
        var onDeletePreset: () -> Void = {}
        var onToggleDeviceTakeover: () -> Void = {}
        var onToggleAutoSampleRate: () -> Void = {}
        var onSelectAtmosMode: (AtmosMode) -> Void = { _ in }
        var onSelectAtmosGain: (AtmosGainPreset) -> Void = { _ in }
        var onSelectOutputGainDB: (Float) -> Void = { _ in }
        var onMatchDryLevel: () -> Void = {}
        var onToggleAutoClipGuard: () -> Void = {}
        var onToggleSignalMonitor: () -> Void = {}
        var onToggleLaunchAtLogin: () -> Void = {}
        var onToggleAutoStandby: () -> Void = {}
        var onOpenPluginWindow: () -> Void = {}
        var onSelectNonePlugin: () -> Void = {}
        var onSelectPluginIndex: (Int) -> Void = { _ in }
        var onOpenPrivacySettings: () -> Void = {}
        var onReconnect: () -> Void = {}
        var onQuit: () -> Void = {}
    }

    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var actions: Actions
    private var viewModel = MenuBarViewModel()
    private var presentedOutputChoice: OutputDeviceInfo?
    private(set) var isMenuOpen: Bool = false

    private let headerItem = NSMenuItem()
    private let headerView = MenuStatusHeaderView(frame: NSRect(x: 0, y: 0, width: 268, height: 46))

    private let privacySettingsItem = NSMenuItem(title: "Open Privacy Settings", action: #selector(handleOpenPrivacySettings), keyEquivalent: "")
    private let playOnItem = NSMenuItem(title: "", action: #selector(handlePlayOnOutput), keyEquivalent: "")
    private let deviceTakeoverItem = NSMenuItem(title: "Enable on This Device", action: #selector(handleToggleDeviceTakeover), keyEquivalent: "")
    private let bypassItem = NSMenuItem(title: "Bypass", action: #selector(handleToggleBypass), keyEquivalent: "b")

    private let presetParentItem = NSMenuItem(title: "Headphones", action: nil, keyEquivalent: "")
    private let presetSubmenu = NSMenu(title: "Headphones")

    private let sourceSubmenuParentItem = NSMenuItem(title: "Source", action: nil, keyEquivalent: "")
    private let sourceSubmenu = NSMenu(title: "Source")

    private let stageSubmenuParentItem = NSMenuItem(title: "Stage", action: nil, keyEquivalent: "")
    private let stageSubmenu = NSMenu(title: "Stage")

    private let openPluginItem = NSMenuItem(title: "Open Plugin", action: #selector(handleOpenPluginWindow), keyEquivalent: "e")
    private let pluginSubmenuParentItem = NSMenuItem(title: "Plugin", action: nil, keyEquivalent: "")
    private let pluginSubmenu = NSMenu(title: "Plugin")

    private let settingsSubmenuParentItem = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
    private let settingsSubmenu = NSMenu(title: "Settings")
    private let signalMonitorItem = NSMenuItem(title: "Signal Monitor", action: #selector(handleToggleSignalMonitor), keyEquivalent: "m")
    private let outputGainParentItem = NSMenuItem(title: "Output Gain · 0.0 dB", action: nil, keyEquivalent: "")
    private let outputGainSubmenu = NSMenu(title: "Output Gain")
    private let autoRateItem = NSMenuItem(title: "Auto Sample Rate", action: #selector(handleToggleAutoSampleRate), keyEquivalent: "")
    private let autoStandbyItem = NSMenuItem(title: "Auto Standby", action: #selector(handleToggleAutoStandby), keyEquivalent: "")
    private let stereoAtmosParentItem = NSMenuItem(title: "Atmos in Stereo Mode", action: nil, keyEquivalent: "")
    private let stereoAtmosSubmenu = NSMenu(title: "Atmos in Stereo Mode")
    private var stereoAtmosItems: [(AtmosMode, NSMenuItem)] = []
    private let atmosGainParentItem = NSMenuItem(title: "Atmos Gain · 0 dB", action: nil, keyEquivalent: "")
    private let atmosGainSubmenu = NSMenu(title: "Atmos Gain")
    private var atmosGainItems: [(AtmosGainPreset, NSMenuItem)] = []
    private let launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(handleToggleLaunchAtLogin), keyEquivalent: "")
    private let reconnectItem = NSMenuItem(title: "Reconnect", action: #selector(handleReconnect), keyEquivalent: "r")

    private let quitItem = NSMenuItem(title: "Quit AudioStage", action: #selector(handleQuit), keyEquivalent: "q")

    init(actions: Actions) {
        self.actions = actions
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        headerView.onClearClipBadge = { [weak self] in
            self?.actions.onResetClipCount()
        }
        configureStatusButton()
        configureMenu()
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

        // The output can change while the menu is open.
        updatePlayOnItem()
        // Skip menu header/submenu rebuilds while menu is closed to eliminate idle main-thread work.
        guard rebuildSubmenus else { return }

        headerView.update(
            title: newModel.outputDeviceSummary,
            subtitle: newModel.statusSummary,
            dotColor: newModel.visualState.dotColor,
            hasClip: newModel.clipCount > 0
        )

        privacySettingsItem.isHidden = !newModel.showPrivacySettingsAction

        deviceTakeoverItem.isEnabled = newModel.canToggleDeviceTakeover
        deviceTakeoverItem.state = newModel.isEnabledForDevice ? .on : .off

        bypassItem.isEnabled = newModel.canToggleBypass
        bypassItem.state = (newModel.canToggleBypass && newModel.isBypassed) ? .on : .off

        rebuildPresetSubmenu(newModel)
        for item in [presetParentItem, stageSubmenuParentItem, pluginSubmenuParentItem, outputGainParentItem] {
            item.isEnabled = newModel.canEditSound
        }

        rebuildSourceSubmenu(
            sourceMode: newModel.sourceMode,
            isExcludeCallsEnabled: newModel.isExcludeCallsEnabled,
            isAtmos714Available: newModel.isAtmos714Available,
            apps: newModel.selectableApps
        )

        rebuildStageSubmenu(model: newModel)

        if let pluginName = newModel.selectedPluginName, !pluginName.isEmpty {
            openPluginItem.title = "Open \(pluginName)"
        } else {
            openPluginItem.title = "Open Plugin"
        }
        openPluginItem.isEnabled = newModel.canOpenPluginWindow

        rebuildPluginSubmenu(
            pluginNames: newModel.availablePluginNames,
            selectedName: newModel.selectedPluginName
        )

        signalMonitorItem.state = newModel.isSignalMonitorVisible ? .on : .off
        rebuildOutputGainSubmenu(
            currentDB: newModel.outputGainDB,
            isAutoClipGuardEnabled: newModel.isAutoClipGuardEnabled,
            isMatching: newModel.isMatchingDryLevel,
            canMatch: newModel.canMatchDryLevel
        )

        autoRateItem.isEnabled = newModel.canToggleSampleRate
        autoRateItem.state = newModel.isAutoSampleRateEnabled ? .on : .off

        autoStandbyItem.isEnabled = true
        autoStandbyItem.state = newModel.isAutoStandbyEnabled ? .on : .off

        stereoAtmosParentItem.isEnabled = !newModel.isAtmos714Active
        for (mode, item) in stereoAtmosItems {
            item.isEnabled = !newModel.isAtmos714Active
            item.state = (mode == newModel.atmosMode) ? .on : .off
        }

        atmosGainParentItem.title = "Atmos Gain · \(newModel.atmosGain.menuTitle)"
        atmosGainParentItem.isEnabled = newModel.canEditSound
        for (preset, item) in atmosGainItems {
            item.state = (preset == newModel.atmosGain) ? .on : .off
        }

        launchAtLoginItem.state = newModel.isLaunchAtLoginEnabled ? .on : .off
    }

    // MARK: - NSMenuDelegate

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        statusItem.menu = nil
        actions.onMenuDidClose()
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

    private func configureMenu() {
        menu.autoenablesItems = false
        menu.delegate = self
        presetSubmenu.autoenablesItems = false
        sourceSubmenu.autoenablesItems = false
        stageSubmenu.autoenablesItems = false
        pluginSubmenu.autoenablesItems = false
        settingsSubmenu.autoenablesItems = false
        outputGainSubmenu.autoenablesItems = false
        stereoAtmosSubmenu.autoenablesItems = false
        atmosGainSubmenu.autoenablesItems = false
        headerItem.view = headerView

        for item in [
            privacySettingsItem,
            playOnItem, deviceTakeoverItem,
            bypassItem,
            openPluginItem,
            signalMonitorItem,
            autoRateItem,
            autoStandbyItem,
            launchAtLoginItem,
            reconnectItem,
            quitItem
        ] {
            item.target = self
        }

        privacySettingsItem.isHidden = true

        presetParentItem.submenu = presetSubmenu
        sourceSubmenuParentItem.submenu = sourceSubmenu
        stageSubmenuParentItem.submenu = stageSubmenu
        pluginSubmenuParentItem.submenu = pluginSubmenu
        outputGainParentItem.submenu = outputGainSubmenu

        stereoAtmosItems = AtmosMode.allCases.map { mode in
            let item = NSMenuItem(title: mode.menuTitle, action: #selector(handleSelectAtmosMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = mode.rawIndex
            stereoAtmosSubmenu.addItem(item)
            return (mode, item)
        }
        stereoAtmosParentItem.submenu = stereoAtmosSubmenu

        atmosGainItems = AtmosGainPreset.allCases.map { preset in
            let item = NSMenuItem(title: preset.menuTitle, action: #selector(handleSelectAtmosGain(_:)), keyEquivalent: "")
            item.target = self
            item.tag = preset.rawIndex
            atmosGainSubmenu.addItem(item)
            return (preset, item)
        }
        atmosGainParentItem.submenu = atmosGainSubmenu

        settingsSubmenu.addItem(outputGainParentItem)
        settingsSubmenu.addItem(.separator())
        settingsSubmenu.addItem(autoRateItem)
        settingsSubmenu.addItem(autoStandbyItem)
        settingsSubmenu.addItem(stereoAtmosParentItem)
        settingsSubmenu.addItem(atmosGainParentItem)
        settingsSubmenu.addItem(.separator())
        settingsSubmenu.addItem(launchAtLoginItem)
        settingsSubmenu.addItem(reconnectItem)
        settingsSubmenuParentItem.submenu = settingsSubmenu

        menu.addItem(headerItem)
        menu.addItem(privacySettingsItem)
        menu.addItem(.separator())
        playOnItem.isHidden = true
        playOnItem.isEnabled = false
        menu.addItem(playOnItem)
        menu.addItem(deviceTakeoverItem)
        menu.addItem(bypassItem)
        menu.addItem(.separator())
        menu.addItem(presetParentItem)
        menu.addItem(sourceSubmenuParentItem)
        menu.addItem(stageSubmenuParentItem)
        menu.addItem(.separator())
        menu.addItem(openPluginItem)
        menu.addItem(pluginSubmenuParentItem)
        menu.addItem(signalMonitorItem)
        menu.addItem(.separator())
        menu.addItem(settingsSubmenuParentItem)
        menu.addItem(quitItem)
    }

    private func preparePlayOnItem() {
        let choice = viewModel.outputChoice
        presentedOutputChoice = choice
        if let choice {
            playOnItem.title = "Play on \(choice.name)"
        }
        playOnItem.isHidden = choice == nil
        playOnItem.isEnabled = choice != nil
        updatePlayOnItem()
    }

    private var canReconnectNow: Bool {
        viewModel.canReconnect && viewModel.outputChoice == nil && playOnItem.isHidden
    }

    private func updatePlayOnItem() {
        // Only a new presentation can bind or re-enable the item, even if the old choice returns.
        if viewModel.outputChoice == nil {
            playOnItem.isHidden = true
        }
        if presentedOutputChoice != viewModel.outputChoice {
            playOnItem.isEnabled = false
        }
        reconnectItem.isEnabled = canReconnectNow
    }

    private func rebuildOutputGainSubmenu(currentDB: Float, isAutoClipGuardEnabled: Bool, isMatching: Bool, canMatch: Bool) {
        let clamped = PreferencesStore.clampOutputGainDB(currentDB)
        outputGainParentItem.title = "Output Gain · \(PreferencesStore.formattedOutputGainDB(clamped))"
        outputGainSubmenu.removeAllItems()

        let matchTitle = isMatching ? "Matching Dry Level..." : "Match Dry Level"
        let matchItem = NSMenuItem(
            title: matchTitle,
            action: #selector(handleMatchDryLevel),
            keyEquivalent: ""
        )
        matchItem.target = self
        matchItem.isEnabled = canMatch && !isMatching
        outputGainSubmenu.addItem(matchItem)

        let resetItem = NSMenuItem(
            title: "Reset · 0.0 dB",
            action: #selector(handleResetOutputGain),
            keyEquivalent: ""
        )
        resetItem.target = self
        resetItem.isEnabled = abs(clamped) >= 0.05
        outputGainSubmenu.addItem(resetItem)

        let clipGuardItem = NSMenuItem(
            title: "Auto Clip Guard",
            action: #selector(handleToggleAutoClipGuard),
            keyEquivalent: ""
        )
        clipGuardItem.target = self
        clipGuardItem.state = isAutoClipGuardEnabled ? .on : .off
        outputGainSubmenu.addItem(clipGuardItem)

        outputGainSubmenu.addItem(.separator())

        var matchedPreset = false
        for presetDB in PreferencesStore.outputGainMenuPresets {
            let item = NSMenuItem(
                title: PreferencesStore.formattedOutputGainDB(presetDB),
                action: #selector(handleSelectOutputGainPreset(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = NSNumber(value: presetDB)
            let isSelected = abs(clamped - presetDB) < 0.05
            if isSelected { matchedPreset = true }
            item.state = isSelected ? .on : .off
            outputGainSubmenu.addItem(item)
        }

        if !matchedPreset {
            outputGainSubmenu.addItem(.separator())
            let customItem = NSMenuItem(
                title: "Matched · \(PreferencesStore.formattedOutputGainDB(clamped))",
                action: nil,
                keyEquivalent: ""
            )
            customItem.state = .on
            customItem.isEnabled = false
            outputGainSubmenu.addItem(customItem)
        }
    }

    private func rebuildPresetSubmenu(_ model: MenuBarViewModel) {
        presetSubmenu.removeAllItems()
        let selected = model.presets.first { $0.id == model.selectedPresetID }
        presetParentItem.title = "Headphones · \(selected?.name ?? "No Preset")\(model.isPresetEdited ? " · Edited" : "")"

        for preset in model.presets {
            let item = NSMenuItem(title: preset.name, action: #selector(handleSelectPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.id
            item.state = preset.id == selected?.id ? .on : .off
            presetSubmenu.addItem(item)
        }
        if !model.presets.isEmpty { presetSubmenu.addItem(.separator()) }

        func add(_ title: String, _ action: Selector, enabled: Bool) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            presetSubmenu.addItem(item)
        }
        if selected != nil {
            add("Save Changes", #selector(handleSavePreset), enabled: model.isPresetEdited)
        }
        add("Save as New Preset…", #selector(handleSavePresetAs), enabled: true)
        if selected != nil {
            add("Rename…", #selector(handleRenamePreset), enabled: true)
            add("Delete…", #selector(handleDeletePreset), enabled: true)
        }
    }

    private func rebuildSourceSubmenu(
        sourceMode: AudioSourceMode,
        isExcludeCallsEnabled: Bool,
        isAtmos714Available: Bool,
        apps: [SelectableAppInfo]
    ) {
        sourceSubmenu.removeAllItems()

        sourceSubmenu.addItem(NSMenuItem.sectionHeader(title: "Stereo Capture"))

        let allItem = NSMenuItem(
            title: "All System Audio",
            action: #selector(handleSelectAllSystemAudio),
            keyEquivalent: ""
        )
        allItem.target = self
        allItem.state = (sourceMode == .allSystemAudio) ? .on : .off
        sourceSubmenu.addItem(allItem)

        let excludeCallsItem = NSMenuItem(
            title: "Exclude Calls",
            action: #selector(handleToggleExcludeCalls),
            keyEquivalent: ""
        )
        excludeCallsItem.target = self
        let isAllSystem = (sourceMode == .allSystemAudio)
        excludeCallsItem.isEnabled = isAllSystem
        excludeCallsItem.state = (isAllSystem && isExcludeCallsEnabled) ? .on : .off
        sourceSubmenu.addItem(excludeCallsItem)
        sourceSubmenu.addItem(.separator())

        if apps.isEmpty {
            let emptyItem = NSMenuItem(title: "No Active Audio Apps", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            sourceSubmenu.addItem(emptyItem)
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
                sourceSubmenu.addItem(item)
            }
        }

        if isAtmos714Available {
            sourceSubmenu.addItem(.separator())
            sourceSubmenu.addItem(NSMenuItem.sectionHeader(title: "Multichannel"))

            let atmosItem = NSMenuItem(
                title: "Atmos 7.1.4",
                action: #selector(handleSelectAtmos714),
                keyEquivalent: ""
            )
            atmosItem.target = self
            atmosItem.state = (sourceMode == .atmos714) ? .on : .off
            sourceSubmenu.addItem(atmosItem)
        }
    }

    private func rebuildStageSubmenu(model: MenuBarViewModel) {
        stageSubmenu.removeAllItems()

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
            stageSubmenu.addItem(NSMenuItem.sectionHeader(title: stereoHeader))
            stageSubmenu.addItem(layoutParent)
            stageSubmenu.addItem(musicEngineParent)
            stageSubmenu.addItem(musicTailParent)
            stageSubmenu.addItem(centerFocusItem)

            stageSubmenu.addItem(.separator())

            let atmosHeader = model.isLiveMultichannelActive ? "Atmos 7.1.4 · Active" : "Atmos 7.1.4"
            stageSubmenu.addItem(NSMenuItem.sectionHeader(title: atmosHeader))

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
            stageSubmenu.addItem(atmosEngineParent)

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
            stageSubmenu.addItem(atmosTailParent)
        } else {
            stageSubmenu.addItem(layoutParent)
            stageSubmenu.addItem(musicEngineParent)
            stageSubmenu.addItem(musicTailParent)
            stageSubmenu.addItem(centerFocusItem)
        }

        stageSubmenu.addItem(.separator())

        let brirAutoLevelItem = NSMenuItem(
            title: "BRIR Auto Level",
            action: #selector(handleToggleBRIRAutoLevel),
            keyEquivalent: ""
        )
        brirAutoLevelItem.target = self
        brirAutoLevelItem.isEnabled = true
        brirAutoLevelItem.state = model.isBRIRAutoLevelEnabled ? .on : .off
        stageSubmenu.addItem(brirAutoLevelItem)

        stageSubmenu.addItem(.separator())

        let importItem = NSMenuItem(
            title: "Import BRIR...",
            action: #selector(handleImportBRIR),
            keyEquivalent: ""
        )
        importItem.target = self
        stageSubmenu.addItem(importItem)

        let openFolderItem = NSMenuItem(
            title: "Open BRIR Folder",
            action: #selector(handleOpenBRIRFolder),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        stageSubmenu.addItem(openFolderItem)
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
        pluginSubmenu.removeAllItems()

        let noneItem = NSMenuItem(
            title: "None",
            action: #selector(handleSelectNonePlugin),
            keyEquivalent: ""
        )
        noneItem.target = self
        noneItem.state = (selectedName == nil) ? .on : .off
        pluginSubmenu.addItem(noneItem)

        guard !pluginNames.isEmpty else { return }
        pluginSubmenu.addItem(.separator())

        for (index, name) in pluginNames.enumerated() {
            let item = NSMenuItem(title: name, action: #selector(handleSelectPlugin(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = (name == selectedName) ? .on : .off
            pluginSubmenu.addItem(item)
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

        isMenuOpen = true
        actions.onMenuWillOpen()
        preparePlayOnItem()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
        isMenuOpen = false
    }

    @objc private func handleSelectPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        actions.onSelectPreset(id)
    }

    @objc private func handleSavePreset() { actions.onSavePreset() }
    @objc private func handleSavePresetAs() { actions.onSavePresetAs() }
    @objc private func handleRenamePreset() { actions.onRenamePreset() }
    @objc private func handleDeletePreset() { actions.onDeletePreset() }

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
        actions.onImportBRIR()
    }

    @objc private func handleOpenBRIRFolder() {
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
        guard playOnItem.isEnabled,
              let choice = presentedOutputChoice,
              choice == viewModel.outputChoice else { return }
        actions.onPlayOnOutput(choice)
    }

    @objc private func handleToggleDeviceTakeover() {
        actions.onToggleDeviceTakeover()
    }

    @objc private func handleToggleAutoSampleRate() {
        actions.onToggleAutoSampleRate()
    }

    @objc private func handleSelectAtmosMode(_ sender: NSMenuItem) {
        actions.onSelectAtmosMode(AtmosMode(rawIndex: sender.tag))
    }

    @objc private func handleSelectAtmosGain(_ sender: NSMenuItem) {
        actions.onSelectAtmosGain(AtmosGainPreset(rawIndex: sender.tag))
    }

    @objc private func handleSelectOutputGainPreset(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else { return }
        actions.onSelectOutputGainDB(number.floatValue)
    }

    @objc private func handleMatchDryLevel() {
        actions.onMatchDryLevel()
    }

    @objc private func handleResetOutputGain() {
        actions.onSelectOutputGainDB(0.0)
    }

    @objc private func handleToggleAutoClipGuard() {
        actions.onToggleAutoClipGuard()
    }

    @objc private func handleToggleSignalMonitor() {
        actions.onToggleSignalMonitor()
    }

    @objc private func handleToggleLaunchAtLogin() {
        actions.onToggleLaunchAtLogin()
    }

    @objc private func handleToggleAutoStandby() {
        actions.onToggleAutoStandby()
    }

    @objc private func handleOpenPluginWindow() {
        actions.onOpenPluginWindow()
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
        guard canReconnectNow else { return }
        actions.onReconnect()
    }

    @objc private func handleQuit() {
        actions.onQuit()
    }
}
