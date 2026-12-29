import CoreAudio
import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite struct PresetLibraryTests {
    private func settings(_ plugin: String?, room: String? = nil) -> PresetSettings {
        PresetSettings(DeviceAudioProfile(selectedPluginID: plugin, spatialModeRaw: "off",
            isWideEnvelopmentEnabled: false, isCenterFocusEnabled: true, musicBRIRFilename: room, atmosBRIRFilename: nil,
            musicBRIRRoomTailRaw: "control", atmosBRIRRoomTailRaw: "full", atmosGainRaw: "zero", outputGainDB: -4))
    }

    @Test func presetsSurviveReopenWithTheirPluginState() throws {
        try IsolatedFixture.withDirectory { root in
            let library = PresetLibrary(directory: root)
            let state: [String: Any] = ["eq": Data([1, 2, 3]), "gain": -2.5]
            let first = try library.create(name: "  HD 800 S ", settings: settings("P", room: "room.wav"), pluginState: state)
            let second = try library.create(name: "hd 800 s", settings: settings(nil), pluginState: nil)
            #expect(first.name == "HD 800 S" && second.name == "hd 800 s 2")
            #expect(throws: PresetLibrary.Failure.self) { try library.create(name: " ", settings: settings(nil), pluginState: nil) }
            try library.rename(second.id, to: "Arya")
            let updated = try library.update(first.id, settings: settings("P"), pluginState: ["gain": 1.0])
            #expect(updated.revision != first.revision && updated.id == first.id)

            let reopened = PresetLibrary(directory: root)
            #expect(reopened.presets.map(\.name) == ["Arya", "HD 800 S"])
            #expect(reopened.preset(first.id)?.pluginState?["gain"] as? Double == 1.0)
            #expect(reopened.preset(first.id)?.settings == settings("P"))
            #expect(reopened.preset(second.id)?.revision == second.revision)
        }
    }

    @Test func anExportedLibraryIsAddedWithoutReplacingAnything() throws {
        try IsolatedFixture.withDirectory { root in
            let old = PresetLibrary(directory: root.appendingPathComponent("old"))
            let tuned = try old.create(name: "Arya", settings: settings("P", room: "room.wav"), pluginState: ["eq": Data([1])])
            _ = try old.create(name: "HD 800 S", settings: settings(nil), pluginState: nil)
            let file = try old.archive()

            let fresh = PresetLibrary(directory: root.appendingPathComponent("new"))
            #expect(try fresh.restore(file).added.count == 2)
            #expect(fresh.preset(tuned.id)?.pluginState?["eq"] as? Data == Data([1]))
            #expect(fresh.preset(tuned.id)?.settings == tuned.settings)
            #expect(try fresh.restore(file).added.isEmpty, "importing twice adds nothing")

            _ = try fresh.update(tuned.id, settings: settings(nil), pluginState: nil)
            #expect(try fresh.restore(file).added.map(\.name) == ["Arya 2"], "a changed preset is kept next to the imported one")
            #expect(try fresh.restore(file).added.isEmpty, "the copy counts as already here")
            #expect(PresetLibrary(directory: fresh.directory).presets.map(\.name) == ["Arya", "Arya 2", "HD 800 S"])

            let damaged = PresetLibrary(directory: root.appendingPathComponent("damaged"))
            try FileManager.default.createDirectory(at: damaged.directory, withIntermediateDirectories: true)
            let kept = damaged.directory.appendingPathComponent("\(tuned.id.uuidString).plist")
            try Data("damaged".utf8).write(to: kept)
            #expect(try damaged.restore(file).added.count == 2)
            #expect(try Data(contentsOf: kept) == Data("damaged".utf8), "a damaged file is never written over")
            #expect(throws: PresetLibrary.Failure.self) { try fresh.restore(Data("other".utf8)) }
        }
    }

    @Test func damagedFilesAreHiddenButNeverTouched() throws {
        try IsolatedFixture.withDirectory { root in
            let bad = root.appendingPathComponent("\(UUID()).plist"), bytes = Data("damaged".utf8)
            try bytes.write(to: bad)
            let library = PresetLibrary(directory: root)
            #expect(library.presets.isEmpty)
            _ = try library.create(name: "New", settings: settings(nil), pluginState: nil)
            #expect(PresetLibrary(directory: root).presets.count == 1)
            #expect(try Data(contentsOf: bad) == bytes)
        }
    }

    @Test func gainsStayWithTheDeviceAndLinksPersist() throws {
        let values = MemoryTestValues(), store = PreferencesStore(values: values)
        var dac = store.currentSettingsProfile(selectedPluginID: "Q")
        dac.outputGainDB = -6
        dac.atmosGainRaw = "plus2"
        let applied = settings(nil, room: "room.wav").applied(to: dac)
        #expect(applied.outputGainDB == -6 && applied.atmosGainRaw == "plus2")
        #expect(applied.selectedPluginID == AUStateStore.nonePluginSentinel && applied.musicBRIRFilename == "room.wav")
        #expect(PresetSettings(applied) == settings(nil, room: "room.wav"))

        #expect(store.presetLink(for: "A") == nil)
        var link = PresetLink()
        link.pluginEdited = true
        store.setPresetLink(link, for: "A")
        store.setPresetLink(PresetLink(), for: "B")
        let reopened = PreferencesStore(values: values)
        #expect(reopened.presetLink(for: "A") == link && reopened.presetLink(for: "B")?.isEdited == false)
    }

    @Test func presetStateMayReplaceAnUnassignedOriginalButNotADamagedFile() throws {
        try IsolatedFixture.withDirectory { root in
            let store = AUStateStore(values: MemoryTestValues(), stateDirectoryURL: root)
            #expect(store.saveState(["eq": 1], forPluginID: "P"))
            #expect(!store.saveState(["eq": 2], forPluginID: "P", deviceUID: "A"))
            #expect(store.assignState(["eq": 2], forPluginID: "P", deviceUID: "A"))
            #expect(store.loadState(forPluginID: "P", deviceUID: "A")?["eq"] as? Int == 2)
            #expect(store.loadState(forPluginID: "P")?["eq"] as? Int == 1)
        }
    }
}

@MainActor @Suite struct OutputHoldTests {
    private final class Mute: SystemMute {
        var active = false, fails = false, engagements = 0
        func engage() -> Bool { engagements += 1; active = !fails; return active }
        func release() { active = false }
    }
    private let dac = OutputHold.Held(uid: "DAC", name: "DAC")

    @Test func staysSilentUntilEndedAndReleasedInOrder() {
        let mute = Mute()
        var present = false
        let hold = OutputHold(mute: mute, present: { _ in present })
        #expect(hold.muteSystem() && hold.hold(dac) && mute.engagements == 1)
        hold.unmute()
        #expect(mute.active && hold.isActive && !hold.hasReturned)
        hold.renew()
        #expect(mute.active && mute.engagements == 2)
        present = true
        #expect(hold.hasReturned && mute.active)
        hold.end()
        #expect(mute.active && !hold.isActive)
        hold.unmute()
        #expect(!mute.active && !hold.isMuting)
    }

    @Test func aFailedMuteIsNeverReportedAsAHold() {
        let mute = Mute()
        mute.fails = true
        let hold = OutputHold(mute: mute, present: { _ in false })
        #expect(!hold.hold(dac) && !hold.isActive && !hold.isMuting)
    }

    private final class Ports: OutputControlIO {
        let uids: [AudioDeviceID: String] = [1: "BlackHole16ch_UID", 2: "BuiltInHeadphoneOutputDevice", 3: "BuiltInSpeakerDevice", 4: "USB"]
        func uid(_ id: AudioDeviceID) -> String? { uids[id] }
        func has(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool { false }
        func writable(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool { false }
        func read(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Float? { nil }
        func write(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32, _ value: Float) -> Bool { false }
    }
    private final class Output: DefaultOutputAccess {
        var uid: String
        init(_ uid: String) { self.uid = uid }
        func current() throws -> String { uid }
        func change(from: String, to: String) throws { uid = to }
    }

    @Test func leavesOnlyTheReceiverAndPrefersSpeakers() {
        let devices = ReceiverDevices(controls: Ports(), ids: { [1, 2, 3, 4] }, name: { _ in "" }, channels: { _, _ in 2 },
            defaultID: { 1 }, output: { _ in throw CocoaError(.fileNoSuchFile) }, rate: { _ in 48000 }, layout: { _ in },
            layoutMatches: { _ in true },
            transport: { [1: kAudioDeviceTransportTypeVirtual, 4: kAudioDeviceTransportTypeUSB][$0] ?? kAudioDeviceTransportTypeBuiltIn })
        let stuck = Output("BlackHole16ch_UID"), chosen = Output("USB")
        OutputHold.leaveReceiver(devices, output: stuck)
        OutputHold.leaveReceiver(devices, output: chosen)
        #expect(stuck.uid == "BuiltInSpeakerDevice" && chosen.uid == "USB")
    }
}

@MainActor @Suite("Focus after a prompt") struct FocusReturnTests {
    @Test func aFlowOfModalsReturnsOnceToTheAppBeforeTheFirst() {
        var front = "Music"
        var returned: [String] = []
        let focus = FocusReturn {
            let before = front
            front = "AudioStage"
            return { returned.append(before) }
        }
        focus {
            _ = focus.modal { 1 }
            focus { _ = focus.modal { 2 } }
            #expect(returned.isEmpty)
        }
        #expect(returned == ["Music"])
        focus {} // No modal, nothing to give back.
        #expect(returned == ["Music"])
    }
}
