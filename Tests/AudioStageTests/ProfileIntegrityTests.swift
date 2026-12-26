import Darwin
import Foundation
import Testing
@testable import AudioStage

@MainActor
private final class MemoryValues: StoreValues {
    var entries: [String: Any] = [:]
    var rejectWrites = false
    var rejectDataReads = false
    private(set) var writes = 0
    func object(forKey key: String) -> Any? { entries[key] }
    func data(forKey key: String) -> Data? { rejectDataReads ? nil : entries[key] as? Data }
    func string(forKey key: String) -> String? { entries[key] as? String }
    func stringArray(forKey key: String) -> [String]? { entries[key] as? [String] }
    func bool(forKey key: String) -> Bool { entries[key] as? Bool ?? false }
    func float(forKey key: String) -> Float { entries[key] as? Float ?? 0 }
    func set(_ value: Any?, forKey key: String) {
        writes += 1
        if !rejectWrites { entries[key] = value }
    }
    func set(_ value: Bool, forKey key: String) { set(value as Any, forKey: key) }
    func set(_ value: Float, forKey key: String) { set(value as Any, forKey: key) }
    func removeObject(forKey key: String) { set(nil, forKey: key) }
}

@MainActor
struct ProfileIntegrityTests {
    private let profiles = "AudioStage.deviceProfilesV2"
    private let blob = "AudioStage.pluginState.P"
    private let migrated = "AudioStage.perDeviceStateMigrated.P"
    private let values = MemoryValues()

    private func plist(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
    }

    private func file(_ root: URL, device: Bool) throws -> URL {
        if !device { return root.appendingPathComponent("P.plist") }
        let folders = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Devices"), includingPropertiesForKeys: nil
        )
        try #require(folders.count == 1 && folders[0].lastPathComponent.hasPrefix("A_"))
        return folders[0].appendingPathComponent("P.plist")
    }

    @Test func profileOutcomesAndRetry() throws {
        let store = PreferencesStore(values: values)
        let profile = store.currentSettingsProfile(selectedPluginID: "P")
        guard case .missing = store.readDeviceProfiles() else { Issue.record("Expected no table"); return }
        values.entries[profiles] = "wrong type"
        guard case .invalid = store.readDeviceProfile(for: "A") else { Issue.record("Expected invalid table"); return }
        #expect(!store.saveDeviceProfile(profile, for: "A"))
        #expect(values.writes == 0)
        let empty = Data("{}".utf8)
        values.entries[profiles] = empty
        values.rejectDataReads = true
        guard case .failed = store.readDeviceProfiles() else { Issue.record("Expected failed read"); return }
        #expect(!store.saveDeviceProfile(profile, for: "A"))
        #expect(values.writes == 0)
        values.rejectDataReads = false
        #expect(store.readDeviceProfiles().storedValue == [:])
        guard case .missing = store.readDeviceProfile(for: "A") else { Issue.record("Expected missing UID"); return }
        values.rejectWrites = true
        #expect(!store.saveDeviceProfile(profile, for: "A"))
        #expect(values.data(forKey: profiles) == empty)
        values.rejectWrites = false
        #expect(store.saveDeviceProfile(profile, for: "A"))
        #expect(PreferencesStore(values: values).readDeviceProfile(for: "A").storedValue == profile)
    }

    @Test func invalidTableIsNeverReplaced() throws {
        let store = PreferencesStore(values: values)
        let original = store.currentSettingsProfile(selectedPluginID: "old")
        let replacement = store.currentSettingsProfile(selectedPluginID: "new")
        let valid = try JSONEncoder().encode(["A": original, "B": original])
        values.entries[profiles] = valid
        try #require(store.deviceProfile(for: "A") == original)
        var table = try #require(JSONSerialization.jsonObject(with: valid) as? [String: [String: Any]])
        table["B"]?["outputGainDB"] = "bad"
        for damaged in [Data([0]), try JSONSerialization.data(withJSONObject: table)] {
            values.entries[profiles] = damaged
            let before = values.writes
            store.saveDeviceProfile(replacement, for: "A")
            #expect(values.writes == before)
            #expect(values.data(forKey: profiles) == damaged)
        }
        values.entries[profiles] = valid
        store.saveDeviceProfile(replacement, for: "A")
        let reopened = PreferencesStore(values: values)
        #expect(reopened.deviceProfile(for: "A") == replacement)
        #expect(reopened.deviceProfile(for: "B") == original)
    }

    @Test(arguments: ["spatialModeRaw", "musicBRIRRoomTailRaw", "atmosBRIRRoomTailRaw", "atmosGainRaw"])
    func unsupportedEnumBlocksOnlyItsDevice(field: String) throws {
        let store = PreferencesStore(values: values)
        let a = store.currentSettingsProfile(selectedPluginID: "A plugin")
        let b = store.currentSettingsProfile(selectedPluginID: "B plugin")
        let encoded = try JSONEncoder().encode(["A": a, "B": b])
        var table = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: [String: Any]])
        table["A"]?[field] = "future-case"
        table["A"]?["extension"] = ["modes": ["one", "two"]]
        table["B"]?["extension"] = ["version": 42]
        let originalA = try #require(table["A"])
        let original = try JSONSerialization.data(withJSONObject: table)
        values.entries[profiles] = original

        guard case .invalid = store.readDeviceProfile(for: "A") else {
            Issue.record("An unsupported profile must be invalid, not missing or applicable")
            return
        }
        #expect(store.deviceProfile(for: "A") == nil)
        #expect(store.readDeviceProfiles().storedValue == ["B": b])
        #expect(store.deviceProfile(for: "B") == b)

        var gainOnly = a
        gainOnly.outputGainDB = -3
        #expect(!store.saveDeviceProfile(gainOnly, for: "A"))
        let decoded = try JSONDecoder().decode([String: DeviceAudioProfile].self, from: original)
        let unsupported = try #require(decoded["A"])
        #expect(!store.saveDeviceProfile(unsupported, for: "B"))
        store.applyDeviceProfileToActivePreferences(unsupported)
        #expect(values.writes == 0)
        #expect(values.data(forKey: profiles) == original)

        var updatedB = b
        updatedB.outputGainDB = -3
        try #require(store.saveDeviceProfile(updatedB, for: "B"))
        let after = try #require(values.data(forKey: profiles))
        let saved = try #require(JSONSerialization.jsonObject(with: after) as? [String: [String: Any]])
        let savedA = try #require(saved["A"])
        #expect(NSDictionary(dictionary: savedA) == NSDictionary(dictionary: originalA))
        #expect(saved["B"]?["extension"] as? [String: Int] == ["version": 42])

        let reopened = PreferencesStore(values: values)
        #expect(reopened.deviceProfile(for: "A") == nil)
        let loadedB = try #require(reopened.deviceProfile(for: "B"))
        #expect(loadedB == updatedB)
        reopened.applyDeviceProfileToActivePreferences(loadedB)
        #expect(reopened.outputGainDB == -3)
    }

    @Test func preservesExtensionsAndClearsRemovedOptions() throws {
        let store = PreferencesStore(values: values)
        var a = store.currentSettingsProfile(selectedPluginID: "old")
        a.musicBRIRFilename = "old.wav"
        let b = store.currentSettingsProfile(selectedPluginID: "neighbor")
        let valid = try JSONEncoder().encode(["A": a, "B": b])
        var table = try #require(JSONSerialization.jsonObject(with: valid) as? [String: [String: Any]])
        table["A"]?["future"] = ["a", "b"]
        table["B"]?["future"] = ["version": 42]
        values.entries[profiles] = try JSONSerialization.data(withJSONObject: table)
        let replacement = store.currentSettingsProfile(selectedPluginID: nil)
        store.saveDeviceProfile(replacement, for: "A")
        let after = try #require(values.data(forKey: profiles))
        let saved = try #require(JSONSerialization.jsonObject(with: after) as? [String: [String: Any]])
        #expect(saved["A"]?["future"] as? [String] == ["a", "b"])
        #expect(saved["B"]?["future"] as? [String: Int] == ["version": 42])
        let reopened = PreferencesStore(values: values)
        #expect(reopened.deviceProfile(for: "A") == replacement)
        #expect(reopened.deviceProfile(for: "B") == b)
    }

    @Test(arguments: [false, true])
    func failedWriteLeavesOriginal(device: Bool) throws {
        try IsolatedFixture.withDirectory { root in
            let blocked = root.appendingPathComponent("blocked", isDirectory: false)
            let marker = Data([42])
            try marker.write(to: blocked, options: .withoutOverwriting)
            let original = try plist(["tag": "original"])
            values.entries[blob] = original
            let store = AUStateStore(values: values, stateDirectoryURL: blocked)
            #expect(!store.saveState(["tag": "replacement"], forPluginID: "P", deviceUID: device ? "A" : nil))
            #expect(try Data(contentsOf: blocked) == marker)
            #expect(values.data(forKey: blob) == original)
            #expect(values.entries[migrated] == nil)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func failedReadBlocksFactoryUntilExplicitReload(device: Bool, transient: Bool) throws {
        try IsolatedFixture.withDirectory { root in
            let uid = device ? "A" : nil
            let writer = AUStateStore(values: values, stateDirectoryURL: root)
            writer.saveState(["tag": "saved"], forPluginID: "P", deviceUID: uid)
            let target = try file(root, device: device)
            let original = try Data(contentsOf: target)
            let store = AUStateStore(values: values, stateDirectoryURL: root)
            let damage = try plist(["wrong root"])
            if transient {
                try #require(chmod(target.path, 0) == 0)
                try #require((try? Data(contentsOf: target)) == nil)
            } else {
                try damage.write(to: target, options: .atomic)
            }
            let read = store.loadState(forPluginID: "P", deviceUID: uid)
            let status = store.readState(forPluginID: "P", deviceUID: uid)
            if transient { try #require(chmod(target.path, 0o600) == 0) }
            try #require(read == nil)
            switch (status, transient) {
            case (.failed, true), (.invalid, false): break
            default: Issue.record("Incorrect AU failure category")
            }
            #expect(!store.saveState(["tag": "factory"], forPluginID: "P", deviceUID: uid))
            #expect(try Data(contentsOf: target) == (transient ? original : damage))
            if !transient { try original.write(to: target, options: .atomic) }
            let loaded = store.loadState(forPluginID: "P", deviceUID: uid)
            #expect(loaded?["tag"] as? String == "saved")
            store.saveState(["tag": "updated"], forPluginID: "P", deviceUID: uid)
            let reopened = AUStateStore(values: values, stateDirectoryURL: root)
            #expect(reopened.loadState(forPluginID: "P", deviceUID: uid)?["tag"] as? String == "updated")
        }
    }

    @Test(arguments: [false, true])
    func unassignedLegacyNeverBecomesAnotherDevicesState(onDisk: Bool) throws {
        try IsolatedFixture.withDirectory { root in
            let original = try plist(["tag": "unassigned"])
            let global = root.appendingPathComponent("P.plist")
            if onDisk { try original.write(to: global, options: .withoutOverwriting) }
            else { values.entries[blob] = original }
            for uid in ["A", "B"] {
                let reopened = AUStateStore(values: values, stateDirectoryURL: root)
                #expect(reopened.loadState(forPluginID: "P", deviceUID: uid) == nil)
                guard case .unresolved = reopened.readState(forPluginID: "P", deviceUID: uid)
                else { Issue.record("Expected unresolved global state"); return }
                #expect(reopened.readState(forPluginID: "P").storedValue?["tag"] as? String == "unassigned")
                #expect(!reopened.saveState(["tag": "factory"], forPluginID: "P", deviceUID: uid))
                let direct = AUStateStore(values: values, stateDirectoryURL: root)
                #expect(!direct.saveState(["tag": "factory"], forPluginID: "P", deviceUID: uid))
                #expect(values.entries[migrated] == nil)
                if onDisk { #expect(try Data(contentsOf: global) == original) }
                else { #expect(values.data(forKey: blob) == original) }
            }
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Devices").path))
            #expect(FileManager.default.fileExists(atPath: global.path) == onDisk)
            #expect(values.writes == 0)
        }
    }

    @Test func existingDeviceIsIndependentOfUnassignedOriginal() throws {
        try IsolatedFixture.withDirectory { root in
            let store = AUStateStore(values: values, stateDirectoryURL: root)
            guard case .missing = store.readState(forPluginID: "P", deviceUID: "A")
            else { Issue.record("Expected fresh device"); return }
            #expect(values.entries[migrated] == nil)
            try #require(store.saveState(["tag": "A"], forPluginID: "P", deviceUID: "A"))
            #expect(values.bool(forKey: migrated))
            let original = try plist(["tag": "legacy"])
            values.entries[blob] = original
            guard case .missing = store.readState(forPluginID: "P", deviceUID: "B")
            else { Issue.record("Previously migrated plugin should not inherit global EQ"); return }
            values.entries[migrated] = nil
            let reopened = AUStateStore(values: values, stateDirectoryURL: root)
            #expect(reopened.loadState(forPluginID: "P", deviceUID: "A")?["tag"] as? String == "A")
            #expect(reopened.saveState(["tag": "A2"], forPluginID: "P", deviceUID: "A"))
            #expect(values.data(forKey: blob) == original)
            #expect(values.entries[migrated] == nil)
            let retry = AUStateStore(values: values, stateDirectoryURL: root)
            #expect(retry.loadState(forPluginID: "P", deviceUID: "A")?["tag"] as? String == "A2")
            guard case .unresolved = retry.readState(forPluginID: "P", deviceUID: "B")
            else { Issue.record("Updating A must not assign the original"); return }
        }
    }

    @Test func exactGlobalBackupAndWriteRetry() throws {
        try IsolatedFixture.withDirectory { root in
            let state = ["tag": "original"]
            let original = try plist(state)
            values.entries[blob] = original
            let store = AUStateStore(values: values, stateDirectoryURL: root)
            #expect(store.readState(forPluginID: "P", deviceUID: "").storedValue?["tag"] as? String == "original")
            #expect(values.writes == 0)
            try #require(chmod(root.path, 0o500) == 0)
            let failed = store.saveState(state, forPluginID: "P")
            try #require(chmod(root.path, 0o700) == 0)
            #expect(!failed)
            #expect(values.data(forKey: blob) == original)
            #expect(values.entries[migrated] == nil)
            #expect(store.saveState(state, forPluginID: "P"))
            let file = root.appendingPathComponent("P.plist")
            #expect(try Data(contentsOf: file) == original)
            #expect(values.entries[blob] == nil)
            #expect(values.entries[migrated] == nil)
            let reopened = AUStateStore(values: values, stateDirectoryURL: root)
            #expect(reopened.loadState(forPluginID: "P")?["tag"] as? String == "original")
            values.entries[blob] = original
            #expect(reopened.saveState(["tag": "different"], forPluginID: "P"))
            #expect(values.data(forKey: blob) == original)
        }
    }

    @Test func deviceWriteFailureCanRetryWithoutFalseMarker() throws {
        try IsolatedFixture.withDirectory { root in
            let store = AUStateStore(values: values, stateDirectoryURL: root)
            let state = ["tag": "A"]
            try #require(chmod(root.path, 0o500) == 0)
            let failed = store.saveState(state, forPluginID: "P", deviceUID: "A")
            try #require(chmod(root.path, 0o700) == 0)
            #expect(!failed)
            #expect(values.entries[migrated] == nil)
            values.rejectWrites = true
            #expect(!store.saveState(state, forPluginID: "P", deviceUID: "A"))
            #expect(values.entries[migrated] == nil)
            values.rejectWrites = false
            #expect(store.saveState(state, forPluginID: "P", deviceUID: "A"))
            #expect(values.bool(forKey: migrated))
            let reopened = AUStateStore(values: values, stateDirectoryURL: root)
            #expect(reopened.loadState(forPluginID: "P", deviceUID: "A")?["tag"] as? String == "A")
        }
    }
}
