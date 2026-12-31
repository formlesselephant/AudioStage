import Foundation
import Testing
@testable import AudioStage

@MainActor
@Suite("Moving Speakers persistence")
struct MovingPersistenceTests {
    @Test("Absent global setting and old device profiles default to off")
    func absentSettingAndLegacyProfile() throws {
        let values = MemoryTestValues()
        let store = PreferencesStore(values: values)
        #expect(!store.movingSpeakers)
        #expect(values.object(forKey: "AudioStage.movingSpeakers") == nil)

        var profile = store.currentSettingsProfile(selectedPluginID: "legacy.plugin")
        profile.isCenterFocusEnabled = true
        profile.outputGainDB = -3
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        fields["movingSpeakers"] = nil
        values.set(try JSONSerialization.data(withJSONObject: ["legacy-device": fields]), forKey: "AudioStage.deviceProfilesV2")

        let restored = PreferencesStore(values: values)
        let old = try #require(restored.deviceProfile(for: "legacy-device"))
        #expect(old.movingSpeakers == nil)
        restored.applyDeviceProfileToActivePreferences(old)
        #expect(!restored.movingSpeakers)
        #expect(restored.isCenterFocusEnabled)
        #expect(restored.outputGainDB == -3)
    }

    @Test("Device profile round-trips enabled state and keeps other fields")
    func deviceProfileRoundTrip() throws {
        let values = MemoryTestValues()
        let store = PreferencesStore(values: values)
        store.movingSpeakers = true
        store.isCenterFocusEnabled = true
        store.outputGainDB = -2
        let profile = store.currentSettingsProfile(selectedPluginID: "plugin.id")
        #expect(store.saveDeviceProfile(profile, for: "moving-device"))

        let restored = PreferencesStore(values: values)
        let decoded = try #require(restored.deviceProfile(for: "moving-device"))
        #expect(decoded.movingSpeakers == true)
        restored.applyDeviceProfileToActivePreferences(decoded)
        #expect(restored.movingSpeakers && restored.isCenterFocusEnabled)
        #expect(restored.outputGainDB == -2)
    }

    @Test("Old preset defaults to off and round-trips new state")
    func presetCompatibilityAndRoundTrip() throws {
        try IsolatedFixture.withDirectory { directory in
            let store = PreferencesStore(values: MemoryTestValues())
            store.movingSpeakers = true
            store.isCenterFocusEnabled = true
            store.outputGainDB = -4
            // A preset with a plugin ID would also require an archived plugin state.
            let settings = PresetSettings(store.currentSettingsProfile(selectedPluginID: nil))
            let library = PresetLibrary(directory: directory)
            let saved = try library.create(name: "Moving", settings: settings, pluginState: nil)
            let reloaded = try #require(PresetLibrary(directory: directory).preset(saved.id))
            #expect(reloaded.settings.movingSpeakers == true)
            #expect(reloaded.settings.isCenterFocusEnabled)

            let url = directory.appendingPathComponent("\(saved.id.uuidString).plist")
            let original = try Data(contentsOf: url)
            var plist = try #require(PropertyListSerialization.propertyList(from: original, format: nil) as? [String: Any])
            var oldSettings = try #require(plist["settings"] as? [String: Any])
            oldSettings["movingSpeakers"] = nil
            plist["settings"] = oldSettings
            let oldData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try oldData.write(to: url)

            let oldPreset = try #require(PresetLibrary(directory: directory).preset(saved.id))
            #expect(oldPreset.settings.movingSpeakers == nil)
            let base = oldPreset.settings.applied(to: store.currentSettingsProfile(selectedPluginID: nil))
            #expect(base.movingSpeakers == nil)
            #expect(base.isCenterFocusEnabled)
            #expect(base.outputGainDB == -4)
        }
    }
}
