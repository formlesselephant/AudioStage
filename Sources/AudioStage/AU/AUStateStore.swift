import Foundation

@MainActor
final class AUStateStore {
    static let nonePluginSentinel = "__none__"

    private let defaults: UserDefaults
    private let legacyStateKeyPrefix = "AudioStage.pluginState."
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

    func saveState(_ fullState: [String: Any], forPluginID pluginID: String) {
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
        writeStateData(data, forPluginID: pluginID)
        // Clean up any legacy UserDefaults blob once persisted to disk.
        defaults.removeObject(forKey: legacyStateKeyPrefix + pluginID)
    }

    func loadState(forPluginID pluginID: String) -> [String: Any]? {
        let fileURL = stateFileURL(forPluginID: pluginID)
        if let fileData = try? Data(contentsOf: fileURL),
           let plist = try? PropertyListSerialization.propertyList(from: fileData, options: [], format: nil) as? [String: Any]
        {
            return plist
        }

        // One-time seamless migration from legacy UserDefaults storage.
        let legacyKey = legacyStateKeyPrefix + pluginID
        guard let legacyData = defaults.data(forKey: legacyKey),
              let plist = try? PropertyListSerialization.propertyList(from: legacyData, options: [], format: nil) as? [String: Any]
        else {
            return nil
        }

        if writeStateData(legacyData, forPluginID: pluginID) {
            defaults.removeObject(forKey: legacyKey)
        }
        return plist
    }

    @discardableResult
    private func writeStateData(_ data: Data, forPluginID pluginID: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: stateDirectoryURL, withIntermediateDirectories: true)
            let url = stateFileURL(forPluginID: pluginID)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func stateFileURL(forPluginID pluginID: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let sanitized = pluginID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let name = sanitized.isEmpty ? "plugin" : String(sanitized)
        return stateDirectoryURL.appendingPathComponent("\(name).plist")
    }
}
