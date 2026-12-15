import AppKit

@MainActor
enum MenuBarVisualState: Equatable {
    case active
    case bypassed
    case paused
    case atmosPassthrough
    case waitingForMusic
    case error

    var iconAlpha: CGFloat {
        switch self {
        case .active:
            return 1.0
        case .bypassed, .paused, .atmosPassthrough:
            return 0.45
        case .waitingForMusic, .error:
            return 0.35
        }
    }

    var dotColor: NSColor {
        switch self {
        case .active:
            return .systemGreen
        case .bypassed:
            return .systemOrange
        case .atmosPassthrough:
            return .systemTeal
        case .paused, .waitingForMusic:
            return .tertiaryLabelColor
        case .error:
            return .systemRed
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .active:
            return "MusicAUHost Active"
        case .bypassed:
            return "MusicAUHost Bypassed"
        case .paused:
            return "MusicAUHost Paused"
        case .atmosPassthrough:
            return "MusicAUHost Atmos Passthrough"
        case .waitingForMusic:
            return "MusicAUHost Waiting for Music"
        case .error:
            return "MusicAUHost Error"
        }
    }
}

@MainActor
struct MenuBarViewModel {
    var visualState: MenuBarVisualState = .waitingForMusic
    var outputDeviceSummary: String = "Not Connected"
    var musicMountSummary: String = "Waiting for Music"
    var isBypassed: Bool = false
    var spatialMode: SpatialMode = .off
    var isWideEnvelopmentEnabled: Bool = false
    var isEnabledForDevice: Bool = false
    var isAutoSampleRateEnabled: Bool = true
    var isAutoAtmosPassthroughEnabled: Bool = true
    var selectedPluginName: String? = nil
    var availablePluginNames: [String] = []
    var canToggleBypass: Bool = false
    var canToggleDeviceTakeover: Bool = false
    var canToggleSampleRate: Bool = false
    var canToggleAtmos: Bool = false
    var canOpenPluginWindow: Bool = false
    var canReconnect: Bool = false
    var showPrivacySettingsAction: Bool = false
}

@MainActor
private final class MenuStatusHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let dotView = NSView()
    private let subtitleLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width]

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 3.5
        dotView.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(dotView)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),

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

    func update(title: String, subtitle: String, dotColor: NSColor) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        dotView.layer?.backgroundColor = dotColor.cgColor
    }
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    struct Actions {
        var onMenuWillOpen: () -> Void = {}
        var onToggleBypass: () -> Void = {}
        var onSelectSpatialMode: (SpatialMode) -> Void = { _ in }
        var onToggleWideEnvelopment: () -> Void = {}
        var onToggleDeviceTakeover: () -> Void = {}
        var onToggleAutoSampleRate: () -> Void = {}
        var onToggleAutoAtmosPassthrough: () -> Void = {}
        var onOpenPluginWindow: () -> Void = {}
        var onSelectPluginIndex: (Int) -> Void = { _ in }
        var onOpenPrivacySettings: () -> Void = {}
        var onReconnect: () -> Void = {}
        var onQuit: () -> Void = {}
    }

    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var actions: Actions
    private var viewModel = MenuBarViewModel()

    private let headerItem = NSMenuItem()
    private let headerView = MenuStatusHeaderView(frame: NSRect(x: 0, y: 0, width: 236, height: 46))

    private let privacySettingsItem = NSMenuItem(title: "Open Privacy Settings", action: #selector(handleOpenPrivacySettings), keyEquivalent: "")
    private let deviceTakeoverItem = NSMenuItem(title: "Enable", action: #selector(handleToggleDeviceTakeover), keyEquivalent: "")
    private let bypassItem = NSMenuItem(title: "Bypass", action: #selector(handleToggleBypass), keyEquivalent: "b")
    private let spatialSubmenuParentItem = NSMenuItem(title: "Spatial", action: nil, keyEquivalent: "")
    private let spatialSubmenu = NSMenu(title: "Spatial")
    private var spatialModeItems: [(SpatialMode, NSMenuItem)] = []
    private let wideEnvelopmentItem = NSMenuItem(title: "Wide Envelopment", action: #selector(handleToggleWideEnvelopment), keyEquivalent: "")
    private let autoRateItem = NSMenuItem(title: "Auto Sample Rate", action: #selector(handleToggleAutoSampleRate), keyEquivalent: "")
    private let autoAtmosItem = NSMenuItem(title: "Auto Atmos Passthrough", action: #selector(handleToggleAutoAtmos), keyEquivalent: "")
    private let openPluginItem = NSMenuItem(title: "Open Plugin UI", action: #selector(handleOpenPluginWindow), keyEquivalent: "e")
    private let pluginSubmenuParentItem = NSMenuItem(title: "Plugin", action: nil, keyEquivalent: "")
    private let pluginSubmenu = NSMenu(title: "Plugin")
    private let reconnectItem = NSMenuItem(title: "Reconnect", action: #selector(handleReconnect), keyEquivalent: "r")
    private let quitItem = NSMenuItem(title: "Quit MusicAUHost", action: #selector(handleQuit), keyEquivalent: "q")

    init(actions: Actions) {
        self.actions = actions
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusButton()
        configureMenu()
        apply(viewModel)
    }

    func apply(_ newModel: MenuBarViewModel) {
        viewModel = newModel

        if let button = statusItem.button {
            button.alphaValue = newModel.visualState.iconAlpha
            button.toolTip = newModel.visualState.accessibilityDescription
            button.image?.accessibilityDescription = newModel.visualState.accessibilityDescription
        }

        headerView.update(
            title: newModel.outputDeviceSummary,
            subtitle: newModel.musicMountSummary,
            dotColor: newModel.visualState.dotColor
        )

        privacySettingsItem.isHidden = !newModel.showPrivacySettingsAction

        deviceTakeoverItem.isEnabled = newModel.canToggleDeviceTakeover
        deviceTakeoverItem.state = newModel.isEnabledForDevice ? .on : .off

        bypassItem.isEnabled = newModel.canToggleBypass
        bypassItem.state = (newModel.canToggleBypass && newModel.isBypassed) ? .on : .off

        for (mode, item) in spatialModeItems {
            item.state = (mode == newModel.spatialMode) ? .on : .off
        }
        let surroundActive = newModel.spatialMode.usesSurroundHRTF
        wideEnvelopmentItem.isEnabled = surroundActive
        wideEnvelopmentItem.state = (surroundActive && newModel.isWideEnvelopmentEnabled) ? .on : .off

        autoRateItem.isEnabled = newModel.canToggleSampleRate
        autoRateItem.state = newModel.isAutoSampleRateEnabled ? .on : .off

        autoAtmosItem.isEnabled = newModel.canToggleAtmos
        autoAtmosItem.state = newModel.isAutoAtmosPassthroughEnabled ? .on : .off

        if let pluginName = newModel.selectedPluginName, !pluginName.isEmpty {
            openPluginItem.title = "Open \(pluginName)"
        } else {
            openPluginItem.title = "Open Plugin UI"
        }
        openPluginItem.isEnabled = newModel.canOpenPluginWindow

        rebuildPluginSubmenu(
            pluginNames: newModel.availablePluginNames,
            selectedName: newModel.selectedPluginName
        )

        reconnectItem.isEnabled = newModel.canReconnect
    }

    // MARK: - NSMenuDelegate

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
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

    /// Custom minimal 3-bar rounded equalizer template icon (Option A).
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
        image.accessibilityDescription = "MusicAUHost"
        return image
    }

    private func configureMenu() {
        menu.autoenablesItems = false
        menu.delegate = self
        spatialSubmenu.autoenablesItems = false
        headerItem.view = headerView

        for item in [privacySettingsItem, deviceTakeoverItem, bypassItem, wideEnvelopmentItem, autoRateItem, autoAtmosItem, openPluginItem, reconnectItem, quitItem] {
            item.target = self
        }

        privacySettingsItem.isHidden = true

        spatialModeItems = SpatialMode.allCases.map { mode in
            let item = NSMenuItem(title: mode.menuTitle, action: #selector(handleSelectSpatialMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(mode.rawIndex)
            spatialSubmenu.addItem(item)
            return (mode, item)
        }
        spatialSubmenu.addItem(.separator())
        spatialSubmenu.addItem(wideEnvelopmentItem)
        spatialSubmenuParentItem.submenu = spatialSubmenu

        pluginSubmenuParentItem.submenu = pluginSubmenu

        menu.addItem(headerItem)
        menu.addItem(privacySettingsItem)
        menu.addItem(.separator())
        menu.addItem(deviceTakeoverItem)
        menu.addItem(bypassItem)
        menu.addItem(spatialSubmenuParentItem)
        menu.addItem(autoRateItem)
        menu.addItem(autoAtmosItem)
        menu.addItem(.separator())
        menu.addItem(openPluginItem)
        menu.addItem(pluginSubmenuParentItem)
        menu.addItem(.separator())
        menu.addItem(reconnectItem)
        menu.addItem(quitItem)
    }

    private func rebuildPluginSubmenu(pluginNames: [String], selectedName: String?) {
        pluginSubmenu.removeAllItems()
        if pluginNames.isEmpty {
            let emptyItem = NSMenuItem(title: "No Plugins Loaded", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            pluginSubmenu.addItem(emptyItem)
            return
        }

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

        actions.onMenuWillOpen()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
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

    @objc private func handleToggleDeviceTakeover() {
        actions.onToggleDeviceTakeover()
    }

    @objc private func handleToggleAutoSampleRate() {
        actions.onToggleAutoSampleRate()
    }

    @objc private func handleToggleAutoAtmos() {
        actions.onToggleAutoAtmosPassthrough()
    }

    @objc private func handleOpenPluginWindow() {
        actions.onOpenPluginWindow()
    }

    @objc private func handleSelectPlugin(_ sender: NSMenuItem) {
        actions.onSelectPluginIndex(sender.tag)
    }

    @objc private func handleOpenPrivacySettings() {
        actions.onOpenPrivacySettings()
    }

    @objc private func handleReconnect() {
        actions.onReconnect()
    }

    @objc private func handleQuit() {
        actions.onQuit()
    }
}
