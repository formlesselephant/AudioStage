import Foundation
import Testing
@testable import AudioStage

@MainActor struct UpmixPersistenceTests {
    @Test func fallbackIsNotAnEdit() throws {
        let values = MemoryTestValues(), store = PreferencesStore(values: values)
        let host = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: RenderLifetimeTests.FakeHAL())
        store.spatialMode = .surround714; store.surroundSound = .spacious; store.isCenterFocusEnabled = true
        host.setSpatialMode(store.spatialMode); host.surroundSound = store.surroundSound
        #expect(host.effectiveSpatialMode == .nearfield)
        host.setMusicBRIREngineWhileStopped(try UpmixTests.room())
        #expect(host.effectiveSpatialMode == .surround714)
        host.setMusicBRIREngineWhileStopped(try offlineImpulse())
        #expect(host.effectiveSpatialMode == .nearfield)
        #expect(store.spatialMode == .surround714 && host.requestedSpatialMode == .surround714)
        host.setMusicBRIREngineWhileStopped(try UpmixTests.room())
        #expect(host.effectiveSpatialMode == .surround714 && host.surroundSound == .spacious)
        host.setMusicBRIREngineWhileStopped(nil)
        store.spatialMode = .nearfield; host.setSpatialMode(store.spatialMode)
        host.setMusicBRIREngineWhileStopped(try UpmixTests.room())
        #expect(host.effectiveSpatialMode == .nearfield && store.isCenterFocusEnabled)
        store.spatialMode = .surround714
        let profile = store.currentSettingsProfile(selectedPluginID: nil)
        #expect(store.saveDeviceProfile(profile, for: "A"))
        store.surroundSound = .focused
        #expect(store.saveDeviceProfile(store.currentSettingsProfile(selectedPluginID: nil), for: "B"))
        let reopened = PreferencesStore(values: values)
        #expect(reopened.deviceProfile(for: "B")?.surroundSound == .focused)
        reopened.applyDeviceProfileToActivePreferences(try #require(reopened.deviceProfile(for: "A")))
        #expect(reopened.surroundSound == .spacious && reopened.isCenterFocusEnabled)
    }

    @Test func oldAndUnknownSettings() throws {
        for raw in ["surround4", "surround6", "surround714"] {
            let values = MemoryTestValues(), store = PreferencesStore(values: values)
            values.set(raw, forKey: "AudioStage.spatialMode")
            values.set(true, forKey: "AudioStage.wideEnvelopmentEnabled")
            #expect(store.spatialMode == .surround714 && store.surroundSound == .focused)
            values.set("invalid", forKey: "AudioStage.surroundSound")
            #expect(store.surroundSound == .focused)
            var profile = store.currentSettingsProfile(selectedPluginID: nil)
            profile.surroundSound = .spacious
            let data = try JSONEncoder().encode(profile)
            var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            fields["spatialModeRaw"] = raw
            fields["surroundSound"] = raw == "surround714" ? "future" : nil
            fields["isWideEnvelopmentEnabled"] = true
            values.set(try JSONSerialization.data(withJSONObject: ["dac": fields]), forKey: "AudioStage.deviceProfilesV2")
            let restored = try #require(store.deviceProfile(for: "dac"))
            #expect(restored.spatialModeRaw == "surround714" && restored.surroundSound == .focused)
            try IsolatedFixture.withDirectory { dir in
                let library = PresetLibrary(directory: dir)
                let item = try library.create(name: "Test", settings: PresetSettings(profile), pluginState: nil)
                let url = dir.appendingPathComponent("\(item.id.uuidString).plist")
                let saved = try Data(contentsOf: url)
                #expect(PresetLibrary(directory: dir).preset(item.id)?.settings.surroundSound == .spacious)
                var plist = try #require(PropertyListSerialization.propertyList(from: saved, format: nil) as? [String: Any])
                var settings = try #require(plist["settings"] as? [String: Any])
                settings["spatialModeRaw"] = raw
                settings["surroundSound"] = raw == "surround714" ? "future" : nil
                settings["isWideEnvelopmentEnabled"] = true
                plist["settings"] = settings
                try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: url)
                let old = try #require(PresetLibrary(directory: dir).preset(item.id))
                #expect(old.settings.spatialModeRaw == "surround714" && old.settings.applied(to: profile).surroundSound == .focused)
            }
        }
    }
}
