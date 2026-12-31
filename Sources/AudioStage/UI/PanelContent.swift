import AppKit

/// The two rooms of Atmos mode. Stereo mode has only the first.
enum StageSide: Int {
    case stereo, atmos
}

/// The columns every row of the panel shares: name, value, action.
@MainActor
enum PanelColumns {
    static let spacing: CGFloat = 8
    static let indent: CGFloat = 12
    static let name: CGFloat = ["Headphones", "Source", "Plugin", "Stage"]
        .map { NSTextField(labelWithString: $0).fittingSize.width }.max()!.rounded(.up)
    static let action: CGFloat = ["Save", "Open", "Match"]
        .map { NSButton(title: $0, target: nil, action: nil).intrinsicContentSize.width }.max()!.rounded(.up)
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
        clipBadgeButton.bezelColor = .systemOrange
        clipBadgeButton.toolTip = "Click to clear clip indicator"
        clipBadgeButton.isHidden = true
        clipBadgeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        clipBadgeButton.translatesAutoresizingMaskIntoConstraints = false

        dotView.imageScaling = .scaleProportionallyUpOrDown
        dotView.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .labelColor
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
        if status.hasPrefix("Stereo · Surround 7.1.4 · ") { return (device, status) }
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

/// Everything inside the control panel. It needs no status item, so it can be built on its own.
@MainActor
final class PanelContent: NSObject, NSMenuDelegate {
    /// The panel may need another size.
    var onLayout: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onTakeKey: () -> Void = {}

    private let actions: StatusBarController.Actions
    private var viewModel = MenuBarViewModel()
    /// Rebuilding a list under the pointer would move what the user is about to choose.
    private var openMenus = 0
    private var hasPendingRows = false
    /// The side picked with Mode. Nil follows the side being heard.
    private var chosenSide: StageSide?
    /// The side the room and tail lists were built for, so a choice lands where it was shown.
    private(set) var shownSide = StageSide.stereo

    private(set) lazy var view = build()
    private lazy var headerView = MenuStatusHeaderView(toggle: processingSwitch)
    let actionButton = NSButton(title: "", target: nil, action: nil)
    private let processingSwitch = NSSwitch()
    private let sourceMenu = NSMenu(title: "Source"), presetMenu = NSMenu(title: "Headphones")
    private let stageMenu = NSMenu(title: "Stage"), pluginMenu = NSMenu(title: "Plugin")
    private let tailMenu = NSMenu(title: "Tail"), layoutMenu = NSMenu(title: "Layout")
    private(set) lazy var sourceButton = pullDown(sourceMenu)
    private(set) lazy var presetButton = pullDown(presetMenu)
    private(set) lazy var stageButton = pullDown(stageMenu)
    private(set) lazy var pluginButton = pullDown(pluginMenu)
    private(set) lazy var tailButton = pullDown(tailMenu)
    private(set) lazy var layoutButton = pullDown(layoutMenu)
    let saveButton = NSButton(title: "Save", target: nil, action: nil)
    let editButton = NSButton(title: "Open", target: nil, action: nil)
    let stageOptionsButton = NSButton(title: "", target: nil, action: nil)
    let modeControl = NSSegmentedControl(labels: ["Stereo", "Atmos"], trackingMode: .selectOne, target: nil, action: nil)
    let moving = NSButton(checkboxWithTitle: "Moving Speakers", target: nil, action: nil)
    private var movingRow: NSGridRow!
    let centerFocus = NSButton(checkboxWithTitle: "Center Focus", target: nil, action: nil)
    let soundControl = NSSegmentedControl(labels: ["Focused", "Spacious"], trackingMode: .selectOne, target: nil, action: nil)
    let matchButton = NSButton(title: "Match", target: nil, action: nil)
    private(set) lazy var outputGain = GainSlider(range: PreferencesStore.outputGainRange, label: "Output Gain", accessory: matchButton)
    let atmosGain = GainSlider(range: PreferencesStore.atmosGainRange, label: "Atmos Gain")
    let monitorButton = NSButton(title: "Monitor", target: nil, action: nil)
    let settingsButton = NSButton(title: "Settings", target: nil, action: nil)
    let quitButton = NSButton(title: "Quit", target: nil, action: nil)
    private let rows = NSGridView(numberOfColumns: 3, rows: 0)
    private var modeRow: NSGridRow!, tailRow: NSGridRow!, layoutRow: NSGridRow!
    private var centerRow: NSGridRow!, soundRow: NSGridRow!
    /// Above the window keeping its size, below the panel's own limits.
    private static let widens = NSLayoutConstraint.Priority(600)

    init(actions: StatusBarController.Actions) {
        self.actions = actions
        super.init()
        headerView.onClearClipBadge = { [weak self] in self?.actions.onResetClipCount() }
        _ = view
    }

    func apply(_ model: MenuBarViewModel, rebuild: Bool = true) {
        viewModel = model
        guard rebuild else { return }
        guard openMenus == 0 else { hasPendingRows = true; return }
        hasPendingRows = false

        // Off means bypassed, also while nothing is running.
        let idle: [MenuBarVisualState] = [.standby, .paused, .atmosPassthrough, .waitingForAudio]
        let status = model.canToggleBypass && model.isBypassed && idle.contains(model.visualState)
            ? "Bypassed" : model.statusSummary
        let header = MenuStatusHeaderView.lines(
            device: model.outputDeviceSummary, status: status,
            room: (Self.heardSide(model) == .atmos ? model.atmosBRIRDisplayName : model.musicBRIRDisplayName) ?? "Built-in")
        headerView.update(
            title: header.title,
            subtitle: header.status,
            detail: model.statusDetail,
            dotColor: model.visualState.dotColor,
            hasClip: model.clipCount > 0
        )

        actionButton.title = model.action?.title ?? ""
        actionButton.isHidden = model.action == nil
        processingSwitch.isEnabled = model.canToggleBypass
        processingSwitch.state = (model.canToggleBypass && !model.isBypassed) ? .on : .off
        processingSwitch.toolTip = processingSwitch.state == .on ? "Turn off to bypass" : "Turn on to process"

        rebuildSourceSubmenu(
            sourceMode: model.sourceMode,
            isExcludeCallsEnabled: model.isExcludeCallsEnabled,
            isAtmos714Available: model.isAtmos714Available,
            apps: model.selectableApps
        )
        setTitle(Self.sourceTitle(model), on: sourceButton)

        rebuildPresetSubmenu(model)
        let preset = model.presets.first { $0.id == model.selectedPresetID }
        setTitle(preset?.name ?? "No Preset", on: presetButton)
        saveButton.isHidden = !(preset != nil && model.isPresetEdited && model.canEditSound)
        presetButton.setAccessibilityLabel(preset != nil && model.isPresetEdited ? "Headphones, edited" : "Headphones")

        rebuildPluginSubmenu(pluginNames: model.availablePluginNames, selectedName: model.selectedPluginName)
        setTitle(model.selectedPluginName ?? "None", on: pluginButton)
        editButton.isHidden = !model.canOpenPluginWindow

        applyStage(model)

        outputGain.show(model.outputGainDB)
        atmosGain.show(model.atmosGainDB)
        atmosGain.isHidden = model.sourceMode != .atmos714
        // "Matching…" would not fit the action column.
        matchButton.isEnabled = model.canMatchDryLevel && !model.isMatchingDryLevel
        matchButton.toolTip = model.isMatchingDryLevel ? "Matching Bypass Loudness…" : "Match Bypass Loudness"
        matchButton.setAccessibilityValue(model.isMatchingDryLevel ? "Matching" : "")
        for control in [stageButton, pluginButton, editButton, stageOptionsButton] as [NSControl] {
            control.isEnabled = model.canEditSound
        }
        outputGain.isEnabled = model.canEditSound
        atmosGain.isEnabled = model.canEditSound

        monitorButton.state = model.isSignalMonitorVisible ? .on : .off
        monitorButton.setAccessibilityValue(model.isSignalMonitorVisible ? "Open" : "Closed")
        onLayout()
    }

    /// The panel starts again from the side being heard.
    func didClose() {
        openMenus = 0
        chosenSide = nil
        apply(viewModel)
    }

    func openPluginWindow() {
        guard viewModel.canOpenPluginWindow else { return }
        openBesidePanel(actions.onOpenPluginWindow)
    }

    static func heardSide(_ model: MenuBarViewModel) -> StageSide {
        model.isAtmos714Active && model.isLiveMultichannelActive ? .atmos : .stereo
    }

    static func roomTitle(_ model: MenuBarViewModel, side: StageSide) -> String {
        switch side {
        case .atmos: return model.atmosBRIRDisplayName ?? "Built-in"
        case .stereo: return model.spatialMode == .off ? "Off" : model.musicBRIRDisplayName ?? "Built-in"
        }
    }

    private func applyStage(_ model: MenuBarViewModel) {
        let expanded = model.isStageExpanded && model.canEditSound
        if !expanded || !model.isAtmos714Active { chosenSide = nil }
        let side = model.isAtmos714Active ? chosenSide ?? Self.heardSide(model) : .stereo
        shownSide = side
        let filename = side == .atmos ? model.atmosBRIRFilename : model.musicBRIRFilename
        let tail = side == .atmos ? model.atmosBRIRRoomTail : model.musicBRIRRoomTail

        stageMenu.removeAllItems()
        populateRoomMenu(stageMenu, activeFilename: filename, presets: model.availableBRIRPresets)
        setTitle(Self.roomTitle(model, side: side), on: stageButton)

        stageOptionsButton.image = NSImage(systemSymbolName: model.isStageExpanded ? "chevron.up" : "chevron.down",
                                           accessibilityDescription: nil)
        stageOptionsButton.setAccessibilityValue(model.isStageExpanded ? "Expanded" : "Collapsed")
        stageOptionsButton.setAccessibilityExpanded(model.isStageExpanded)

        modeControl.selectedSegment = side.rawValue
        tailMenu.removeAllItems()
        for option in BRIRRoomTail.allCases {
            let item = NSMenuItem(title: option.menuTitle, action: #selector(handleSelectTail(_:)), keyEquivalent: "")
            item.target = self
            item.tag = option.rawIndex
            item.state = option == tail ? .on : .off
            tailMenu.addItem(item)
        }
        setTitle(tail.shortTitle, on: tailButton)
        tailButton.isEnabled = filename != nil

        let supported = model.musicBRIRFilename != nil && model.musicBRIRSupportsSurround
        let layout = RoomSelection.mode(model.spatialMode, hasSurround: supported)
        layoutMenu.removeAllItems()
        for mode in SpatialMode.allCases {
            let item = NSMenuItem(title: mode.menuTitle, action: #selector(handleSelectSpatialMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(mode.rawIndex)
            item.isEnabled = supported || !mode.isSurround
            if !item.isEnabled { item.toolTip = "Choose a room with surround speakers" }
            item.state = mode == layout ? .on : .off
            layoutMenu.addItem(item)
        }
        setTitle(layout.menuTitle, on: layoutButton)

        let hasCenter = model.musicBRIRFilename != nil && model.musicBRIRSupportsCenter && layout != .off
        centerFocus.isEnabled = hasCenter
        centerFocus.state = hasCenter && model.isCenterFocusEnabled ? .on : .off
        soundControl.isEnabled = model.canEditSound
        soundControl.selectedSegment = model.surroundSound == .focused ? 0 : 1

        modeRow.isHidden = !(expanded && model.isAtmos714Active)
        tailRow.isHidden = !expanded
        layoutRow.isHidden = !(expanded && side == .stereo)
        centerRow.isHidden = layoutRow.isHidden || layout.isSurround
        soundRow.isHidden = layoutRow.isHidden || !layout.isSurround
        moving.state = model.movingSpeakers ? .on : .off
        movingRow.isHidden = !expanded || !(side == .atmos
            ? model.atmosIdeal && model.atmosMode == .fullProcessing
            : model.musicIdeal && layout.isSurround)
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) { openMenus += 1 }

    func menuDidClose(_ menu: NSMenu) {
        openMenus = max(0, openMenus - 1)
        // The chosen item still has to deliver its action, so keep it alive until then.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.openMenus == 0, self.hasPendingRows else { return }
                self.apply(self.viewModel)
            }
        }
    }

    // MARK: - Layout

    static func sourceTitle(_ model: MenuBarViewModel) -> String {
        switch model.sourceMode {
        case .allSystemAudio: return "All System Audio"
        case .atmos714: return "Atmos 7.1.4"
        case .selectedApps:
            let names = model.selectableApps.filter(\.isSelected).map(\.displayName)
            return names.count > 1 ? "\(names.count) Apps" : names.first ?? "Selected Apps"
        }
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

    private func build() -> NSView {
        func wire(_ control: NSControl, _ action: Selector) {
            control.target = self
            control.action = action
        }
        func command(_ button: NSButton, _ action: Selector, _ key: String) {
            wire(button, action)
            button.keyEquivalent = key
            button.keyEquivalentModifierMask = .command
        }
        wire(actionButton, #selector(handleAction))
        actionButton.tintProminence = .primary
        wire(saveButton, #selector(handleSavePreset))
        saveButton.toolTip = "Save Changes"
        saveButton.setAccessibilityLabel("Save Changes")
        wire(editButton, #selector(handleOpenPluginWindow))
        editButton.toolTip = "Open Plugin Window (⌘E)"
        editButton.setAccessibilityLabel("Open Plugin Window")
        wire(stageOptionsButton, #selector(handleStageOptions))
        stageOptionsButton.imagePosition = .imageOnly
        stageOptionsButton.toolTip = "Stage Options"
        stageOptionsButton.setAccessibilityLabel("Stage options")
        wire(modeControl, #selector(handleMode))
        modeControl.segmentDistribution = .fillEqually
        modeControl.setAccessibilityLabel("Mode")
        wire(centerFocus, #selector(handleToggleCenterFocus))
        wire(moving, #selector(handleToggleMoving))
        moving.toolTip = "Places sounds between speakers exactly where they belong"
        wire(soundControl, #selector(handleSound))
        soundControl.segmentDistribution = .fillEqually
        soundControl.setAccessibilityLabel("Sound")
        soundControl.setToolTip("Firm vocals and a solid front", forSegment: 0)
        soundControl.setToolTip("A larger space around you", forSegment: 1)
        wire(matchButton, #selector(handleMatchDryLevel))
        matchButton.setAccessibilityLabel("Match Bypass Loudness")
        command(monitorButton, #selector(handleToggleSignalMonitor), "m")
        monitorButton.setButtonType(.pushOnPushOff)
        command(settingsButton, #selector(handleOpenSettings), ",")
        command(quitButton, #selector(handleQuit), "q")
        wire(processingSwitch, #selector(handleToggleBypass))
        processingSwitch.setAccessibilityLabel("AudioStage processing")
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
        for control in [sourceButton, presetButton, stageButton, pluginButton, tailButton, layoutButton, modeControl, soundControl] as [NSControl] {
            control.setContentHuggingPriority(.init(1), for: .horizontal)
            control.setContentCompressionResistancePriority(Self.widens, for: .horizontal)
        }

        @discardableResult
        func row(_ name: String, _ value: NSView, _ action: NSView? = nil, indented: Bool = false) -> NSGridRow {
            let label = NSTextField(labelWithString: name)
            var cell: NSView = label
            if indented {
                let inset = NSStackView(views: [label])
                inset.edgeInsets.left = PanelColumns.indent
                cell = inset
            }
            return rows.addRow(with: [cell, value, action ?? NSGridCell.emptyContentView])
        }
        row("Source", sourceButton)
        row("Headphones", presetButton, saveButton)
        row("Plugin", pluginButton, editButton)
        row("Stage", stageButton, stageOptionsButton)
        modeRow = row("Mode", modeControl, indented: true)
        tailRow = row("Tail", tailButton, indented: true)
        layoutRow = row("Layout", layoutButton, indented: true)
        func checkRow(_ box: NSButton) -> NSGridRow {
            let added = row("", box)
            added.mergeCells(in: NSRange(location: 1, length: 2))
            added.cell(at: 1).xPlacement = .leading
            return added
        }
        centerRow = checkRow(centerFocus)
        soundRow = row("Sound", soundControl, indented: true)
        movingRow = checkRow(moving)
        centerRow.height = soundControl.intrinsicContentSize.height
        soundRow.height = soundControl.intrinsicContentSize.height
        movingRow.height = centerRow.height
        rows.yPlacement = .center
        rows.rowSpacing = PanelColumns.spacing
        rows.columnSpacing = PanelColumns.spacing
        rows.column(at: 0).width = PanelColumns.name
        rows.column(at: 0).xPlacement = .leading
        rows.column(at: 1).xPlacement = .fill
        rows.column(at: 2).width = PanelColumns.action
        rows.column(at: 2).xPlacement = .fill

        let footer = NSStackView(views: [monitorButton, settingsButton, quitButton])
        footer.distribution = .fillEqually
        footer.spacing = PanelColumns.spacing

        let gains = stack([outputGain, atmosGain], spacing: 8)
        let root = stack([headerView, actionButton, line(), rows, line(), gains, line(), footer], spacing: 12)
        root.edgeInsets = NSEdgeInsets(top: 16, left: 0, bottom: 12, right: 0)
        for constraint in root.constraints where (constraint.firstItem as? NSView)?.superview === root {
            if constraint.firstAttribute == .leading { constraint.constant = 16 }
            if constraint.firstAttribute == .trailing { constraint.constant = -16 }
        }
        return root
    }

    // MARK: - Lists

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

    private func populateRoomMenu(
        _ targetMenu: NSMenu,
        activeFilename: String?,
        presets: [BRIRPreset]
    ) {
        func add(_ title: String, _ filename: String?) {
            let item = NSMenuItem(title: title, action: #selector(handleSelectRoom(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = filename
            item.state = activeFilename == filename ? .on : .off
            targetMenu.addItem(item)
        }
        add("Built-in", nil)

        let virtual = presets.filter { $0.category == .virtual }
        if !virtual.isEmpty {
            targetMenu.addItem(.separator())
            targetMenu.addItem(NSMenuItem.sectionHeader(title: "Virtual"))
            for preset in virtual { add(preset.menuTitle, preset.filename) }
        }

        let standard = presets.filter { $0.category == .preset }
        let personal = presets.filter { $0.category == .personal }

        targetMenu.addItem(.separator())
        targetMenu.addItem(NSMenuItem.sectionHeader(title: "Rooms"))
        if standard.isEmpty {
            let empty = NSMenuItem(title: "No Rooms", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            targetMenu.addItem(empty)
        }
        for preset in standard { add(preset.menuTitle, preset.filename) }

        guard !personal.isEmpty else { return }
        targetMenu.addItem(.separator())
        targetMenu.addItem(NSMenuItem.sectionHeader(title: "Personal"))
        for preset in personal { add(preset.menuTitle, preset.filename) }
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

    @objc private func handleSelectPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        actions.onSelectPreset(id)
    }

    @objc private func handleSavePreset() { actions.onSavePreset() }
    @objc private func handleSavePresetAs() { actions.onSavePresetAs() }
    @objc private func handleRenamePreset() { actions.onRenamePreset() }
    @objc private func handleDeletePreset() { actions.onDeletePreset() }
    @objc private func handleExportPresets() { onDismiss(); actions.onExportPresets() }
    @objc private func handleImportPresets() { onDismiss(); actions.onImportPresets() }
    @objc private func handleOpenSettings() { openBesidePanel(actions.onOpenSettings) }

    /// The panel stays for the next choice, and takes the keyboard back for its shortcuts and Esc.
    private func openBesidePanel(_ open: () -> Void) {
        open()
        onTakeKey()
    }

    @objc private func handleToggleBypass() { actions.onToggleBypass() }

    @objc private func handleSelectSpatialMode(_ sender: NSMenuItem) {
        if let mode = SpatialMode.allCases.first(where: { Int($0.rawIndex) == sender.tag }) {
            actions.onSelectSpatialMode(mode)
        }
    }

    @objc private func handleSound() {
        actions.onSelectSound(soundControl.selectedSegment == 0 ? .focused : .spacious)
    }
    @objc private func handleToggleMoving() { actions.onToggleMoving() }
    @objc private func handleToggleCenterFocus() { actions.onToggleCenterFocus() }

    @objc private func handleSelectRoom(_ sender: NSMenuItem) {
        let select = shownSide == .atmos ? actions.onSelectAtmosBRIR : actions.onSelectMusicBRIR
        select(sender.representedObject as? String)
    }

    @objc private func handleSelectTail(_ sender: NSMenuItem) {
        let select = shownSide == .atmos ? actions.onSelectAtmosBRIRRoomTail : actions.onSelectMusicBRIRRoomTail
        select(BRIRRoomTail(rawIndex: sender.tag))
    }

    @objc private func handleStageOptions() { actions.onExpandStage(!viewModel.isStageExpanded) }

    @objc private func handleMode() {
        chosenSide = StageSide(rawValue: modeControl.selectedSegment)
        apply(viewModel)
    }

    @objc private func handleSelectAllSystemAudio() { actions.onSelectAllSystemAudio() }
    @objc private func handleToggleExcludeCalls() { actions.onToggleExcludeCalls() }
    @objc private func handleSelectAtmos714() { actions.onSelectAtmos714() }

    @objc private func handleToggleAppSource(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        actions.onToggleAppBundleID(bundleID)
    }

    @objc private func handleAction() {
        guard let action = viewModel.action else { return }
        if action == .chooseRoom { stageButton.performClick(nil) } else { actions.onAction(action) }
    }

    @objc private func handleMatchDryLevel() { actions.onMatchDryLevel() }
    @objc private func handleToggleSignalMonitor() { openBesidePanel(actions.onToggleSignalMonitor) }
    @objc private func handleOpenPluginWindow() { openPluginWindow() }

    @objc private func handleSelectNonePlugin() { actions.onSelectNonePlugin() }

    @objc private func handleSelectPlugin(_ sender: NSMenuItem) {
        actions.onSelectPluginIndex(sender.tag)
    }

    @objc private func handleQuit() { actions.onQuit() }
}
