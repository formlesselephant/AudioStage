import Darwin
import Foundation

@MainActor
final class AUStateStore {
    nonisolated static let nonePluginSentinel = "__none__"

    private let defaults: any StoreValues
    private let legacyStateKeyPrefix = "AudioStage.pluginState."
    private let perDeviceMigratedKeyPrefix = "AudioStage.perDeviceStateMigrated."
    private let lastPluginKey = "AudioStage.lastSelectedPluginID"
    private let stateDirectoryURL: URL
    // A save-time probe cannot prove the host restored the original. Require
    // a new, successful host read of this same destination after an error.
    private var needsReload: Set<URL> = []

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

    init(values: any StoreValues, stateDirectoryURL: URL) {
        self.defaults = values
        self.stateDirectoryURL = stateDirectoryURL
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

    /// nil/empty UID is explicitly global, never a fallback for an unknown device.
    /// Reading a global original does not migrate, delete or assign it.
    func readState(forPluginID pluginID: String, deviceUID: String? = nil) -> StoreRead<[String: Any]> {
        let url = stateURL(pluginID: pluginID, deviceUID: deviceUID)
        let result = inspect(url, pluginID: pluginID, deviceUID: deviceUID)
        switch result {
        case .value, .missing: needsReload.remove(url)
        case .invalid, .failed, .unresolved: needsReload.insert(url)
        }
        return result
    }

    func loadState(forPluginID pluginID: String, deviceUID: String? = nil) -> [String: Any]? {
        readState(forPluginID: pluginID, deviceUID: deviceUID).storedValue
    }

    @discardableResult
    func saveState(_ fullState: [String: Any], forPluginID pluginID: String, deviceUID: String? = nil) -> Bool {
        let url = stateURL(pluginID: pluginID, deviceUID: deviceUID)
        guard !needsReload.contains(url),
              PropertyListSerialization.propertyList(fullState, isValidFor: .binary),
              let data = try? PropertyListSerialization.data(fromPropertyList: fullState, format: .binary, options: 0)
        else { return false }

        // Also protect originals on a direct save with no preceding host read.
        let existing = inspect(url, pluginID: pluginID, deviceUID: deviceUID)
        switch existing {
        case .value, .missing: break
        case .invalid, .failed, .unresolved: return false
        }
        guard writeStateData(data, to: url) else { return false }

        if let deviceUID, !deviceUID.isEmpty {
            // Updating a proven device copy must not resolve a separate
            // global original. Retry a failed marker write on the next save.
            let key = perDeviceMigratedKeyPrefix + pluginID
            if !defaults.bool(forKey: key), case .missing = globalState(pluginID) {
                defaults.set(true, forKey: key)
                return defaults.bool(forKey: key)
            }
        } else {
            // A device write or an unrelated global save isn't a backup of
            // the defaults blob. Retire only the exact, verified global copy.
            let key = legacyStateKeyPrefix + pluginID
            if defaults.data(forKey: key) == data {
                defaults.removeObject(forKey: key)
                return defaults.object(forKey: key) == nil
            }
        }
        return true
    }

    /// The user chose this state for this device by picking a preset. An unassigned global
    /// original is not a conflict and stays untouched; a damaged device file still is.
    func assignState(_ state: [String: Any], forPluginID pluginID: String, deviceUID: String) -> Bool {
        guard !deviceUID.isEmpty else { return false }
        let url = stateURL(pluginID: pluginID, deviceUID: deviceUID)
        switch readPlist(at: url) {
        case .value, .missing: break
        case .invalid, .failed, .unresolved: return false
        }
        guard PropertyListSerialization.propertyList(state, isValidFor: .binary),
              let data = try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0),
              writeStateData(data, to: url) else { return false }
        needsReload.remove(url)
        return true
    }

    private func inspect(_ url: URL, pluginID: String, deviceUID: String?) -> StoreRead<[String: Any]> {
        guard let deviceUID, !deviceUID.isEmpty else { return globalState(pluginID) }
        let device = readPlist(at: url)
        guard case .missing = device else { return device }
        if let raw = defaults.object(forKey: perDeviceMigratedKeyPrefix + pluginID) {
            guard let migrated = raw as? Bool else { return .invalid }
            if migrated { return .missing }
        }
        // Neither legacy representation records its owner. A failed first
        // attempt followed by reopening on a different device looks identical.
        return globalState(pluginID).flatMap { _ in .unresolved }
    }

    private func globalState(_ pluginID: String) -> StoreRead<[String: Any]> {
        let file = readPlist(at: legacyStateFileURL(forPluginID: pluginID))
        guard case .missing = file else { return file }
        return defaults.readData(forKey: legacyStateKeyPrefix + pluginID).flatMap(decodePlist)
    }

    private func decodePlist(_ data: Data) -> StoreRead<[String: Any]> {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return .invalid }
        return .value(plist)
    }

    private func readPlist(at url: URL) -> StoreRead<[String: Any]> {
        // Only ENOENT is absence. Reject links and wrong node types in the
        // store, including a regular file blocking a device directory.
        var path = stateDirectoryURL
        let components = url.pathComponents.dropFirst(path.pathComponents.count)
        var info = stat()
        for component in components {
            guard lstat(path.path, &info) == 0 else { return errno == ENOENT ? .missing : .failed }
            guard (info.st_mode & S_IFMT) == S_IFDIR else { return .failed }
            path.appendPathComponent(component, isDirectory: false)
        }
        guard lstat(url.path, &info) == 0 else { return errno == ENOENT ? .missing : .failed }
        guard (info.st_mode & S_IFMT) == S_IFREG else { return .failed }
        guard let data = try? Data(contentsOf: url) else { return .failed }
        return decodePlist(data)
    }

    private func writeStateData(_ data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return try Data(contentsOf: url) == data
        } catch {
            return false
        }
    }

    private func stateURL(pluginID: String, deviceUID: String?) -> URL {
        guard let deviceUID, !deviceUID.isEmpty else { return legacyStateFileURL(forPluginID: pluginID) }
        return deviceStateFileURL(deviceUID: deviceUID, pluginID: pluginID)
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
