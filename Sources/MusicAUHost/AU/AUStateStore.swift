import Foundation

@MainActor
final class AUStateStore {
    private let defaults: UserDefaults
    private let stateKeyPrefix = "MusicAUHost.pluginState."
    private let lastPluginKey = "MusicAUHost.lastSelectedPluginID"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        defaults.set(data, forKey: stateKeyPrefix + pluginID)
    }

    func loadState(forPluginID pluginID: String) -> [String: Any]? {
        guard let data = defaults.data(forKey: stateKeyPrefix + pluginID) else {
            return nil
        }
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) else {
            return nil
        }
        return plist as? [String: Any]
    }
}
