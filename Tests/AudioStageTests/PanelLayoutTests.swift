import AppKit
import Testing
@testable import AudioStage

@MainActor
@Suite("Panel layout", .serialized)
struct PanelLayoutTests {
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    private static func room(_ name: String, _ category: BRIRCategory = .preset) -> BRIRPreset {
        BRIRPreset(filename: "\(name).wav", displayName: name, url: URL(fileURLWithPath: "/nonexistent/\(name).wav"),
                   channelCount: 14, format: .hesuvi14ch, sourceSampleRate: 48_000, durationSeconds: 1, category: category)
    }

    private static func stereo(expanded: Bool = false) -> MenuBarViewModel {
        var model = MenuBarViewModel()
        model.visualState = .active
        model.outputDeviceSummary = "Desk DAC · 96 kHz"
        model.statusSummary = "Stereo · Nearfield"
        model.isEnabledForDevice = true
        model.canToggleBypass = true
        model.canEditSound = true
        model.canOpenPluginWindow = true
        model.canMatchDryLevel = true
        model.selectedPluginName = "ZL Equalizer 2"
        model.availablePluginNames = ["ZL Equalizer 2"]
        model.presets = [.init(id: UUID(), name: "Open")]
        model.selectedPresetID = model.presets[0].id
        model.availableBRIRPresets = [room("Studio - BBC"), room("Cinema - ASH Hall")]
        model.spatialMode = .nearfield
        model.musicBRIRFilename = "Studio - BBC.wav"
        model.musicBRIRDisplayName = "Studio - BBC"
        model.musicBRIRSupportsCenter = true
        model.musicBRIRSupportsSurround = true
        model.isStageExpanded = expanded
        return model
    }

    private static func atmos() -> MenuBarViewModel {
        var model = stereo(expanded: true)
        model.visualState = .atmosActive
        model.statusSummary = "Atmos 7.1.4"
        model.sourceMode = .atmos714
        model.isAtmos714Active = true
        model.isLiveMultichannelActive = true
        model.atmosBRIRFilename = "Cinema - ASH Hall.wav"
        model.atmosBRIRDisplayName = "Cinema - ASH Hall"
        model.atmosGainDB = 6
        return model
    }

    private static func host(_ content: PanelContent) -> NSWindow {
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: ControlPanel.width, height: 100),
                               styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let box = NSBox()
        box.boxType = .custom
        box.borderWidth = 0
        box.contentViewMargins = .zero
        box.fillColor = .windowBackgroundColor
        let view = content.view
        view.translatesAutoresizingMaskIntoConstraints = false
        box.contentView?.addSubview(view)
        window.contentView = box
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: box.topAnchor),
            view.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: ControlPanel.width),
            view.widthAnchor.constraint(lessThanOrEqualToConstant: ControlPanel.maxWidth)
        ])
        return window
    }

    private static func layout(_ window: NSWindow) {
        guard let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        window.setContentSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
    }

    /// The edges the eye sees, in window coordinates.
    private static func edges(_ view: NSView) -> NSRect {
        view.convert(view.alignmentRect(forFrame: view.bounds), to: nil)
    }

    private static func visible(_ view: NSView) -> Bool { !view.isHiddenOrHasHiddenAncestor && view.window != nil }

    private func checkColumns(_ content: PanelContent, _ name: String) throws {
        let values = [content.sourceButton, content.presetButton, content.pluginButton, content.stageButton,
                      content.tailButton, content.layoutButton, content.modeControl].filter(Self.visible)
        let actions = [content.saveButton, content.editButton, content.stageOptionsButton, content.matchButton]
            .filter(Self.visible)
        for (views, label) in [(values, "value"), (actions, "action")] {
            let first = Self.edges(views[0])
            for view in views {
                let edge = Self.edges(view)
                #expect(abs(edge.minX - first.minX) < 0.6 && abs(edge.maxX - first.maxX) < 0.6,
                        "\(name) \(label) \(view.className) \(edge) vs \(first)")
            }
        }
        #expect(abs(Self.edges(content.outputGain.valueLabel).maxX - Self.edges(content.stageButton).maxX) < 2.6, "\(name) gain value")
        let buttons: [NSView] = values + actions
            + [content.monitorButton, content.settingsButton, content.quitButton, content.actionButton].filter(Self.visible)
        let height = Self.edges(content.sourceButton).height
        for button in buttons {
            #expect(abs(Self.edges(button).height - height) < 0.6,
                    "\(name) height \(button.className) \((button as? NSButton)?.title ?? "") \(Self.edges(button).height) vs \(height)")
        }
        let footer = [content.monitorButton, content.settingsButton, content.quitButton].map { Self.edges($0).width }
        #expect(footer.max()! - footer.min()! < 1.1, "\(name) footer \(footer)")
    }

    @Test("Columns line up and every panel button has one height, in all states")
    func panel() throws {
        _ = NSApplication.shared
        var edited = Self.stereo(expanded: true)
        edited.isPresetEdited = true
        edited.outputGainDB = -3.5
        edited.isCenterFocusEnabled = true
        var surround = Self.stereo(expanded: true)
        surround.spatialMode = .surround714
        var error = Self.stereo()
        error.visualState = .error
        error.statusSummary = "Room did not load"
        error.action = .chooseRoom
        var off = MenuBarViewModel()
        off.outputDeviceSummary = "New DAC · 48 kHz"
        off.statusSummary = "AudioStage is off for this device"
        off.action = .enableDevice
        var long = Self.stereo()
        long.action = .playOn(.init(id: 1, uid: "u", name: "MacBook Air Speakers", sampleRate: 48_000,
                                    availableSampleRates: [48_000]))
        long.musicBRIRDisplayName = "A Personal Room With a Rather Long Name Indeed"

        var states: [(String, MenuBarViewModel, Bool)] = [
            ("stereo-collapsed", Self.stereo(), false), ("stereo-expanded-edited", edited, false),
            ("surround-expanded", surround, false), ("atmos-expanded", Self.atmos(), false),
            ("atmos-stereo-side", Self.atmos(), true), ("error-action", error, false),
            ("not-enabled", off, false)
        ]
        states.append(("long-names", long, false))
        for (name, model, stereoSide) in states {
            let content = PanelContent(actions: .init())
            let window = Self.host(content)
            content.apply(model)
            if stereoSide {
                content.modeControl.selectedSegment = StageSide.stereo.rawValue
                _ = content.modeControl.sendAction(content.modeControl.action, to: content.modeControl.target)
            }
            Self.layout(window)
            try checkColumns(content, name)
            let width = content.view.frame.width
            #expect(width >= ControlPanel.width && width <= ControlPanel.maxWidth)
            try Self.shoot(window, name)
        }
    }

    @Test func surroundSoundStates() throws {
        _ = NSApplication.shared
        var selection = SurroundSound.focused
        let content = PanelContent(actions: .init(onSelectSound: { selection = $0 }))
        let window = Self.host(content)
        var firstHeight: CGFloat?
        for (key, choice) in [("off", SpatialMode.off), ("nearfield", .nearfield), ("surround714", .surround714), ("builtin", .surround714)] {
            var model = Self.stereo(expanded: true)
            let builtin = key == "builtin"
            let heard = RoomSelection.mode(choice, hasSurround: !builtin)
            model.statusSummary = "Stereo · \(heard.menuTitle)" + (builtin ? "" : " · Reference - Ideal")
            model.spatialMode = choice
            model.availableBRIRPresets = [Self.room("Reference - Ideal", .virtual)]
            model.musicBRIRFilename = builtin ? nil : "Reference - Ideal.wav"
            model.musicBRIRDisplayName = builtin ? nil : "Reference - Ideal"
            model.musicBRIRSupportsSurround = !builtin
            model.musicBRIRSupportsCenter = !builtin
            content.apply(model)
            Self.layout(window)
            #expect(Self.visible(content.layoutButton))
            #expect(Self.visible(content.soundControl) == heard.isSurround)
            #expect(Self.visible(content.centerFocus) != heard.isSurround)
            #expect(content.centerFocus.isEnabled == (!builtin && choice != .off))
            let items = Array(content.layoutButton.itemArray.suffix(3))
            #expect(items.map(\.title) == ["Off", "Nearfield", "Surround 7.1.4"])
            #expect(items.last?.isEnabled == !builtin)
            #expect(items[Int(heard.rawIndex)].state == .on)
            if builtin { #expect(items.last?.toolTip == "Choose a room with surround speakers") }
            if let firstHeight { #expect(window.frame.height == firstHeight) } else { firstHeight = window.frame.height }
            try Self.shoot(window, key)
            if heard.isSurround {
                #expect(content.soundControl.selectedSegment == 0)
                content.soundControl.selectedSegment = 1
                _ = content.soundControl.sendAction(content.soundControl.action, to: content.soundControl.target)
                #expect(selection == .spacious)
            }
        }
        content.apply(Self.atmos()); Self.layout(window)
        #expect(!Self.visible(content.layoutButton) && !Self.visible(content.soundControl) && !Self.visible(content.centerFocus))
    }

    @Test("Hiding Save and resetting a gain move nothing")
    func nothingMoves() {
        _ = NSApplication.shared
        let content = PanelContent(actions: .init())
        let window = Self.host(content)
        var model = Self.stereo()
        model.isPresetEdited = true
        model.outputGainDB = 4
        content.apply(model)
        Self.layout(window)
        let views: [NSView] = [content.presetButton, content.pluginButton, content.editButton,
                               content.stageButton, content.outputGain.valueLabel, content.matchButton]
        let before = views.map(Self.edges)
        #expect(!content.saveButton.isHidden)
        model.isPresetEdited = false
        content.apply(model)
        content.outputGain.resetButton.performClick(nil)
        Self.layout(window)
        #expect(content.saveButton.isHidden && content.outputGain.resetButton.isHidden)
        #expect(views.map(Self.edges) == before)
    }

    @Test("Stage follows the heard side unless Mode picks the other")
    func sides() {
        _ = NSApplication.shared
        var chosen: [String] = []
        var actions = StatusBarController.Actions()
        actions.onSelectMusicBRIR = { _ in chosen.append("stereo") }
        actions.onSelectAtmosBRIR = { _ in chosen.append("atmos") }
        let content = PanelContent(actions: actions)
        func pickRoom() {
            guard let item = content.stageButton.menu?.item(withTitle: "Built-in") else { return }
            _ = NSApp.sendAction(item.action!, to: item.target, from: item)
        }
        func pick(_ side: StageSide) {
            content.modeControl.selectedSegment = side.rawValue
            _ = content.modeControl.sendAction(content.modeControl.action, to: content.modeControl.target)
        }
        var model = Self.atmos()
        content.apply(model)
        #expect(content.shownSide == .atmos && content.stageButton.itemTitle(at: 0) == "Cinema - ASH Hall")
        #expect(content.layoutButton.isHiddenOrHasHiddenAncestor)
        pickRoom()
        pick(.stereo)
        #expect(content.stageButton.itemTitle(at: 0) == "Studio - BBC" && !content.layoutButton.isHiddenOrHasHiddenAncestor)
        pickRoom()
        #expect(chosen == ["atmos", "stereo"])
        model.isStageExpanded = false
        content.apply(model)
        #expect(content.shownSide == .atmos)
        model.isStageExpanded = true
        content.apply(model)
        pick(.stereo)
        content.didClose()
        #expect(content.shownSide == .atmos)

        model = Self.stereo()
        model.spatialMode = .off
        content.apply(model)
        #expect(content.stageButton.itemTitle(at: 0) == "Off")
        #expect(!(content.stageButton.menu?.items.map(\.title).contains("Personal") ?? true))
    }

    @Test("Virtual rooms have their own group between Built-in and Rooms")
    func virtualRooms() {
        let content = PanelContent(actions: .init())
        var model = Self.stereo()
        model.availableBRIRPresets = [Self.room("Studio - Ideal", .virtual), Self.room("Studio - BBC")]
        content.apply(model)
        let titles = content.stageButton.menu?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
        #expect(titles.firstIndex(of: "Virtual") == titles.firstIndex(of: "Built-in").map { $0 + 1 })
        #expect((titles.firstIndex(of: "Virtual") ?? .max) < (titles.firstIndex(of: "Rooms") ?? 0))
    }

    @Test("Moving Speakers row visibility, toggle, and five offscreen panel states")
    func movingSpeakers() throws {
        _ = NSApplication.shared
        var toggleCount = 0
        let content = PanelContent(actions: .init(onToggleMoving: { toggleCount += 1 }))
        let window = Self.host(content)

        var atmosIdeal = Self.atmos()
        atmosIdeal.atmosBRIRFilename = "Reference - Ideal.wav"
        atmosIdeal.atmosBRIRDisplayName = "Reference - Ideal"
        atmosIdeal.availableBRIRPresets = [Self.room("Reference - Ideal", .virtual), Self.room("Cinema - ASH Hall")]
        atmosIdeal.statusSummary = "Atmos 7.1.4 · Full Processing · Reference - Ideal"
        atmosIdeal.atmosIdeal = true
        // Atmos in stereo has no say while the source is Atmos, whatever it is set to.
        #expect(atmosIdeal.atmosMode == .eqOnly)
        atmosIdeal.movingSpeakers = true
        content.apply(atmosIdeal)
        Self.layout(window)
        #expect(Self.visible(content.moving))
        #expect(content.moving.title == "Moving Speakers" && content.moving.state == .on)
        #expect(content.moving.toolTip == "Places sounds between speakers exactly where they belong")
        try Self.shoot(window, "moving-atmos-ideal-on")
        content.moving.performClick(nil)
        #expect(toggleCount == 1)
        content.apply({ var value = atmosIdeal; value.movingSpeakers = false; return value }())
        #expect(content.moving.state == .off && Self.visible(content.moving))
        try Self.shoot(window, "moving-atmos-ideal-off")

        var atmosOther = Self.atmos()
        atmosOther.availableBRIRPresets = [Self.room("Reference - Ideal", .virtual), Self.room("Cinema - ASH Hall")]
        atmosOther.statusSummary = "Atmos 7.1.4 · Full Processing · Cinema - ASH Hall"
        atmosOther.atmosIdeal = false
        atmosOther.atmosMode = .fullProcessing
        atmosOther.movingSpeakers = true
        content.apply(atmosOther)
        Self.layout(window)
        #expect(!Self.visible(content.moving))
        #expect(content.moving.state == .on, "Hiding the row must preserve the preference")
        try Self.shoot(window, "moving-atmos-other-room")

        var stereoIdeal = Self.stereo(expanded: true)
        stereoIdeal.spatialMode = .surround714
        stereoIdeal.musicBRIRFilename = "Studio - Ideal.wav"
        stereoIdeal.musicBRIRDisplayName = "Studio - Ideal"
        stereoIdeal.availableBRIRPresets = [Self.room("Studio - Ideal", .virtual), Self.room("Studio - BBC")]
        stereoIdeal.statusSummary = "Stereo · Surround 7.1.4 · Studio - Ideal"
        stereoIdeal.musicIdeal = true
        stereoIdeal.movingSpeakers = true
        content.apply(stereoIdeal)
        Self.layout(window)
        #expect(Self.visible(content.moving))
        #expect(content.moving.state == .on)
        try Self.shoot(window, "moving-stereo-ideal-surround")

        var stereoOff = stereoIdeal
        stereoOff.spatialMode = .off
        stereoOff.statusSummary = "Stereo · Off"
        content.apply(stereoOff)
        Self.layout(window)
        #expect(!Self.visible(content.moving))
        #expect(content.moving.state == .on, "Off must hide without clearing the preference")
        try Self.shoot(window, "moving-stereo-ideal-off")
    }

    @Test("Only a new overrun counts, and for a few seconds")
    func overruns() {
        var watch = OverrunWatch()
        let readings: [(UInt64, Double)] = [(5, 0), (6, 1), (6, 3.9), (6, 4.1), (0, 5)]
        let recent = readings.map { watch.isRecent(count: $0.0, now: $0.1) }
        #expect(recent == [false, true, true, false, false])
    }

    @Test("Settings has the room options")
    func settings() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(actions: .init())
        let window = controller.makeWindow()
        var model = Self.stereo()
        model.activeDeviceName = "Desk DAC"
        model.canToggleDeviceTakeover = true
        controller.fill(model)
        window.contentView?.layoutSubtreeIfNeeded()
        try Self.shoot(window, "settings")
    }

    private static func shoot(_ window: NSWindow, _ name: String) throws {
        let root = ProcessInfo.processInfo.environment["AUDIOSTAGE_TEST_TMP"] ?? NSTemporaryDirectory()
        let folder = URL(fileURLWithPath: root).appendingPathComponent("panel-shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            guard let view = window.contentView?.superview ?? window.contentView else { return }
            view.layoutSubtreeIfNeeded()
            view.display()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: folder.appendingPathComponent("\(name)-\(suffix).png"))
        }
    }
}
