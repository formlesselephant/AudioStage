import AppKit

/// One page with the options that are set once and rarely touched again.
@MainActor
final class SettingsWindowController: NSObject {
    struct Actions {
        var onToggleDevice: () -> Void = {}
        var onToggleAutoSampleRate: () -> Void = {}
        var onToggleAutoStandby: () -> Void = {}
        var onToggleAutoClipGuard: () -> Void = {}
        var onSelectAtmosMode: (AtmosMode) -> Void = { _ in }
        var onToggleLaunchAtLogin: () -> Void = {}
        var onToggleRoomLevel: () -> Void = {}
        var onImportRoom: () -> Void = {}
        var onOpenRoomsFolder: () -> Void = {}
        var onReconnect: () -> Void = {}
    }

    private let actions: Actions
    private let device = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoRate = NSButton(checkboxWithTitle: "Match sample rate to the track", target: nil, action: nil)
    private let autoStandby = NSButton(checkboxWithTitle: "Stand by when nothing plays", target: nil, action: nil)
    private let clipGuard = NSButton(checkboxWithTitle: "Lower Output Gain when it clips", target: nil, action: nil)
    private let atmosMode = NSPopUpButton(frame: .zero, pullsDown: false)
    private let launchAtLogin = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let reconnect = NSButton(title: "Reconnect", target: nil, action: nil)
    private let roomLevel = NSButton(checkboxWithTitle: "Match room loudness", target: nil, action: nil)
    private let importRoom = NSButton(title: "Import Room…", target: nil, action: nil)
    private let roomsFolder = NSButton(title: "Open Rooms Folder", target: nil, action: nil)
    private var window: NSWindow?

    init(actions: Actions) {
        self.actions = actions
        super.init()
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        let target = window ?? makeWindow()
        window = target
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
    }

    func apply(_ model: MenuBarViewModel) {
        if isVisible { fill(model) }
    }

    func fill(_ model: MenuBarViewModel) {
        device.title = model.activeDeviceName.map { "Use AudioStage on \($0)" } ?? "Use AudioStage on This Device"
        device.isEnabled = model.canToggleDeviceTakeover
        device.state = model.isEnabledForDevice ? .on : .off
        autoRate.isEnabled = model.canToggleSampleRate
        autoRate.state = model.isAutoSampleRateEnabled ? .on : .off
        autoStandby.state = model.isAutoStandbyEnabled ? .on : .off
        clipGuard.state = model.isAutoClipGuardEnabled ? .on : .off
        atmosMode.isEnabled = !model.isAtmos714Active
        atmosMode.selectItem(at: AtmosMode.allCases.firstIndex(of: model.atmosMode) ?? 0)
        launchAtLogin.state = model.isLaunchAtLoginEnabled ? .on : .off
        reconnect.isEnabled = model.canReconnect
        roomLevel.state = model.isBRIRAutoLevelEnabled ? .on : .off
    }

    func makeWindow() -> NSWindow {
        for (button, action) in [(device, #selector(toggleDevice)), (autoRate, #selector(toggleRate)),
                                 (autoStandby, #selector(toggleStandby)), (clipGuard, #selector(toggleGuard)),
                                 (launchAtLogin, #selector(toggleLaunch)), (reconnect, #selector(reconnectNow)),
                                 (roomLevel, #selector(toggleRoomLevel)), (importRoom, #selector(importRoomFile)),
                                 (roomsFolder, #selector(openRoomsFolder))] {
            button.target = self
            button.action = action
        }
        device.cell?.lineBreakMode = .byTruncatingTail
        atmosMode.addItems(withTitles: AtmosMode.allCases.map(\.menuTitle))
        atmosMode.target = self
        atmosMode.action = #selector(selectMode)
        atmosMode.toolTip = "What to do with Atmos tracks while Source is stereo"
        reconnect.toolTip = "Restarts processing on the current output"

        func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }
        let empty = NSGridCell.emptyContentView
        let roomButtons = NSStackView(views: [importRoom, roomsFolder])
        let grid = NSGridView(views: [
            [label("Device:"), device],
            [empty, reconnect],
            [label("Playback:"), autoRate],
            [empty, autoStandby],
            [empty, clipGuard],
            [label("Rooms:"), roomLevel],
            [empty, roomButtons],
            [label("Atmos in stereo:"), atmosMode],
            [label("General:"), launchAtLogin]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        for row in [2, 5, 7, 8] { grid.row(at: row).topPadding = 10 }
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            device.widthAnchor.constraint(equalToConstant: 280)
        ])
        let window = SettingsWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "AudioStage Settings"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
        window.moveClearOfControlPanel()
        return window
    }

    @objc private func toggleDevice() { actions.onToggleDevice() }
    @objc private func toggleRate() { actions.onToggleAutoSampleRate() }
    @objc private func toggleStandby() { actions.onToggleAutoStandby() }
    @objc private func toggleGuard() { actions.onToggleAutoClipGuard() }
    @objc private func toggleLaunch() { actions.onToggleLaunchAtLogin() }
    @objc private func reconnectNow() { actions.onReconnect() }
    @objc private func toggleRoomLevel() { actions.onToggleRoomLevel() }
    @objc private func importRoomFile() { actions.onImportRoom() }
    @objc private func openRoomsFolder() { actions.onOpenRoomsFolder() }
    @objc private func selectMode() { actions.onSelectAtmosMode(AtmosMode.allCases[max(0, atmosMode.indexOfSelectedItem)]) }
}

/// A menu bar app has no Window menu, so the usual keys need handling here.
private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { performClose(nil) }
}
