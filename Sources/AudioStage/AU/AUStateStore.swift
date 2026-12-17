import Foundation

@MainActor
final class AUStateStore {
    static let nonePluginSentinel = "__none__"

    private let defaults: UserDefaults
    private let legacyStateKeyPrefix = "AudioStage.pluginState."
    private let perDeviceMigratedKeyPrefix = "AudioStage.perDeviceStateMigrated."
    private let lastPluginKey = "AudioStage.lastSelectedPluginID"
    private let stateDirectoryURL: URL

    init(defaults: UserDefaults = .standard, stateDirectoryURL: URL? = nil) {
        self.defaults = defaults
        if let stateDirectoryURL {
            self.stateDirectoryURL = stateDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.stateDirectoryURL = appSupport
                .appendingPathComponent("AudioStage", isDirectory: true)
                .appendingPathComponent("PluginStates", isDirectory: true)
        }
    }

    var lastSelectedPluginID: String? {
        get { defaults.string(forKey: lastPluginKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: lastPluginKey)
            } else {
                defaults.removeObject(forKey: lastPluginKey)
            }
        }
    }

    var isExplicitlyNoneSelected: Bool {
        lastSelectedPluginID == Self.nonePluginSentinel
    }

    func saveState(_ fullState: [String: Any], forPluginID pluginID: String, deviceUID: String? = nil) {
        guard PropertyListSerialization.propertyList(fullState, isValidFor: .binary) else {
            return
        }
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: fullState,
            format: .binary,
            options: 0
        ) else {
            return
        }

        if let deviceUID, !deviceUID.isEmpty {
            let url = deviceStateFileURL(deviceUID: deviceUID, pluginID: pluginID)
            if writeStateData(data, to: url) {
                defaults.set(true, forKey: perDeviceMigratedKeyPrefix + pluginID)
            }
        } else {
            let url = legacyStateFileURL(forPluginID: pluginID)
            writeStateData(data, to: url)
        }
        // Clean up any legacy UserDefaults blob once persisted to disk.
        defaults.removeObject(forKey: legacyStateKeyPrefix + pluginID)
    }

    /// Loads saved plugin state scoped to `deviceUID`.
    /// Plan A (Anti-Contamination):
    /// - If a per-device plist exists for `(deviceUID, pluginID)`, returns it.
    /// - On first upgrade only (before `pluginID` has been migrated), migrates the legacy global
    ///   state into the first active device so existing users do not lose their current EQ.
    /// - For any brand-new / never-configured device after migration, returns `nil` so the plugin
    ///   starts cleanly at its factory Flat default instead of inheriting another headphone's EQ.
    func loadState(forPluginID pluginID: String, deviceUID: String? = nil) -> [String: Any]? {
        if let deviceUID, !deviceUID.isEmpty {
            let perDeviceURL = deviceStateFileURL(deviceUID: deviceUID, pluginID: pluginID)
            if let plist = readPlist(at: perDeviceURL) {
                return plist
            }

            let migratedKey = perDeviceMigratedKeyPrefix + pluginID
            if !defaults.bool(forKey: migratedKey) {
                if let legacy = loadLegacyGlobalState(forPluginID: pluginID) {
                    saveState(legacy, forPluginID: pluginID, deviceUID: deviceUID)
                    return legacy
                }
                defaults.set(true, forKey: migratedKey)
            }
            return nil
        }

        return loadLegacyGlobalState(forPluginID: pluginID)
    }

    private func loadLegacyGlobalState(forPluginID pluginID: String) -> [String: Any]? {
        let fileURL = legacyStateFileURL(forPluginID: pluginID)
        if let plist = readPlist(at: fileURL) {
            return plist
        }

        // One-time seamless migration from legacy UserDefaults storage.
        let legacyKey = legacyStateKeyPrefix + pluginID
        guard let legacyData = defaults.data(forKey: legacyKey),
              let plist = try? PropertyListSerialization.propertyList(from: legacyData, options: [], format: nil) as? [String: Any]
        else {
            return nil
        }

        if writeStateData(legacyData, to: fileURL) {
            defaults.removeObject(forKey: legacyKey)
        }
        return plist
    }

    private func readPlist(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else {
            return nil
        }
        return plist
    }

    @discardableResult
    private func writeStateData(_ data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func legacyStateFileURL(forPluginID pluginID: String) -> URL {
        stateDirectoryURL.appendingPathComponent("\(Self.sanitizedFilename(pluginID, fallback: "plugin")).plist")
    }

    private func deviceStateFileURL(deviceUID: String, pluginID: String) -> URL {
        let prefix = String(Self.sanitizedFilename(deviceUID, fallback: "device").prefix(24))
        let folderName = "\(prefix)_\(Self.stableHashHex(deviceUID))"
        let pluginName = Self.sanitizedFilename(pluginID, fallback: "plugin")
        return stateDirectoryURL
            .appendingPathComponent("Devices", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent("\(pluginName).plist")
    }

    private static func sanitizedFilename(_ raw: String, fallback: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let sanitized = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let trimmed = String(sanitized).trimmingCharacters(in: CharacterSet(charactersIn: "_."))
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func stableHashHex(_ input: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(format: "%08x", UInt32(hash & 0xFFFFFFFF))
    }
}
