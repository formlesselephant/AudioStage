import Foundation

@MainActor
final class AUStateStore {
    static let nonePluginSentinel = "__none__"

    private let defaults: UserDefaults
    private let stateKeyPrefix = "AudioStage.pluginState."
    private let lastPluginKey = "AudioStage.lastSelectedPluginID"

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
