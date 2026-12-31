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
    var surroundSound: SurroundSound = .focused
    var isCenterFocusEnabled: Bool = false
    var movingSpeakers = false
    var musicIdeal = false
    var atmosIdeal = false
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
    var musicBRIRSupportsSurround: Bool = false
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
    var action: PanelAction? = nil
    var isStageExpanded = false
    var canEditSound = false
    var presets: [PresetItem] = []
    var selectedPresetID: UUID? = nil
    var isPresetEdited = false
    var canToggleDeviceTakeover: Bool = false
    var canToggleSampleRate: Bool = false
    var canOpenPluginWindow: Bool = false
    var canReconnect: Bool = false
}

@MainActor
final class StatusBarController: NSObject {
    struct Actions {
        var onWillOpen: () -> Void = {}
        var onResetClipCount: () -> Void = {}
        var onToggleBypass: () -> Void = {}
        var onSelectSpatialMode: (SpatialMode) -> Void = { _ in }
        var onSelectSound: (SurroundSound) -> Void = { _ in }
        var onToggleCenterFocus: () -> Void = {}
        var onToggleMoving: () -> Void = {}
        var onSelectMusicBRIR: (String?) -> Void = { _ in }
        var onSelectAtmosBRIR: (String?) -> Void = { _ in }
        var onSelectMusicBRIRRoomTail: (BRIRRoomTail) -> Void = { _ in }
        var onSelectAtmosBRIRRoomTail: (BRIRRoomTail) -> Void = { _ in }
        var onExpandStage: (Bool) -> Void = { _ in }
        var onSelectAllSystemAudio: () -> Void = {}
        var onToggleExcludeCalls: () -> Void = {}
        var onSelectAtmos714: () -> Void = {}
        var onToggleAppBundleID: (String) -> Void = { _ in }
        /// Everything but `chooseRoom`, which only opens the Stage list.
        var onAction: (PanelAction) -> Void = { _ in }
        var onDidClose: () -> Void = {}
        var onSelectPreset: (UUID) -> Void = { _ in }
        var onSavePreset: () -> Void = {}
        var onSavePresetAs: () -> Void = {}
        var onRenamePreset: () -> Void = {}
        var onDeletePreset: () -> Void = {}
        var onExportPresets: () -> Void = {}
        var onImportPresets: () -> Void = {}
        var onOpenSettings: () -> Void = {}
        var onAtmosGain: (_ db: Float, _ finished: Bool) -> Void = { _, _ in }
        var onOutputGain: (_ db: Float, _ finished: Bool) -> Void = { _, _ in }
        var onMatchDryLevel: () -> Void = {}
        var onToggleSignalMonitor: () -> Void = {}
        var onOpenPluginWindow: () -> Void = {}
        var onSelectNonePlugin: () -> Void = {}
        var onSelectPluginIndex: (Int) -> Void = { _ in }
        var onReconnect: () -> Void = {}
        var onQuit: () -> Void = {}
    }

    private let statusItem: NSStatusItem
    private var actions: Actions
    private var viewModel = MenuBarViewModel()
    private let content: PanelContent
    private lazy var panel = ControlPanel(content: content.view)
    /// When the panel last opened or closed, or Bypass was switched, in system uptime.
    private var lastToggle = -1.0

    var isOpen: Bool { panel.isVisible }

    init(actions: Actions) {
        self.actions = actions
        self.content = PanelContent(actions: actions)
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusButton()
        content.onLayout = { [weak self] in
            if let self, self.panel.isVisible { self.panel.fit() }
        }
        content.onDismiss = { [weak self] in self?.panel.dismiss() }
        content.onTakeKey = { [weak self] in
            if let self, self.panel.isVisible { self.panel.makeKey() }
        }
        panel.onClose = { [weak self] in self?.panelDidClose() }
        panel.onCommandKey = { [weak self] key in
            guard let self else { return false }
            switch key {
            case "b" where self.viewModel.canToggleBypass: self.actions.onToggleBypass()
            case "e" where self.viewModel.canOpenPluginWindow && self.viewModel.canEditSound: self.content.openPluginWindow()
            case "r" where self.viewModel.canReconnect: self.actions.onReconnect()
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

        // Nothing in the panel is visible while it is closed.
        content.apply(newModel, rebuild: rebuildSubmenus)
    }

    private func panelDidClose() {
        lastToggle = ProcessInfo.processInfo.systemUptime
        statusItem.expandedInterfaceSession?.cancel()
        content.didClose()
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

    private var anchor: NSRect? {
        // The item's whole place in the menu bar, a little wider than its button.
        statusItem.button?.window?.frame
    }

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
