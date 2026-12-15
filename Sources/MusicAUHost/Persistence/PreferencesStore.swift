import Foundation

enum SpatialMode: String, Sendable, CaseIterable {
    case off
    case nearfield
    case surround4
    case surround6

    var rawIndex: UInt8 {
        switch self {
        case .off: return 0
        case .nearfield: return 1
        case .surround4: return 2
        case .surround6: return 3
        }
    }

    var usesNearfieldFront: Bool {
        self != .off
    }

    var usesSurroundHRTF: Bool {
        self == .surround4 || self == .surround6
    }

    var menuTitle: String {
        switch self {
        case .off: return "Off"
        case .nearfield: return "Nearfield"
        case .surround4: return "Surround 4.0"
        case .surround6: return "Surround 6.0"
        }
    }
}

@MainActor
final class PreferencesStore {
    private let defaults: UserDefaults

    private let enabledDevicesKey = "MusicAUHost.enabledDeviceUIDs"
    private let autoSampleRateKey = "MusicAUHost.autoSampleRateEnabled"
    private let autoAtmosKey = "MusicAUHost.autoAtmosPassthroughEnabled"
    private let pluginWindowPinnedKey = "MusicAUHost.pluginWindowPinned"
    private let legacyCrossfeedKey = "MusicAUHost.crossfeedEnabled"
    private let spatialModeKey = "MusicAUHost.spatialMode"
    private let wideEnvelopmentKey = "MusicAUHost.wideEnvelopmentEnabled"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Allowlist of output device UIDs where EQ takeover is enabled.
    /// Any device not explicitly marked here defaults to native passthrough.
    var enabledDeviceUIDs: Set<String> {
        get {
            Set(defaults.stringArray(forKey: enabledDevicesKey) ?? [])
        }
        set {
            defaults.set(Array(newValue).sorted(), forKey: enabledDevicesKey)
        }
    }

    func isDeviceEnabled(_ deviceUID: String) -> Bool {
        enabledDeviceUIDs.contains(deviceUID)
    }

    func setDeviceEnabled(_ enabled: Bool, for deviceUID: String) {
        var set = enabledDeviceUIDs
        if enabled {
            set.insert(deviceUID)
        } else {
            set.remove(deviceUID)
        }
        enabledDeviceUIDs = set
    }

    var isAutoSampleRateEnabled: Bool {
        get {
            if defaults.object(forKey: autoSampleRateKey) == nil {
                return true
            }
            return defaults.bool(forKey: autoSampleRateKey)
        }
        set {
            defaults.set(newValue, forKey: autoSampleRateKey)
        }
    }

    var isAutoAtmosPassthroughEnabled: Bool {
        get {
            if defaults.object(forKey: autoAtmosKey) == nil {
                return true
            }
            return defaults.bool(forKey: autoAtmosKey)
        }
        set {
            defaults.set(newValue, forKey: autoAtmosKey)
        }
    }

    var isPluginWindowPinned: Bool {
        get {
            if defaults.object(forKey: pluginWindowPinnedKey) == nil {
                return true
            }
            return defaults.bool(forKey: pluginWindowPinnedKey)
        }
        set {
            defaults.set(newValue, forKey: pluginWindowPinnedKey)
        }
    }

    var spatialMode: SpatialMode {
        get {
            if let raw = defaults.string(forKey: spatialModeKey),
               let parsed = SpatialMode(rawValue: raw)
            {
                return parsed
            }
            // Migrate seamlessly from the earlier Crossfeed toggle.
            return defaults.bool(forKey: legacyCrossfeedKey) ? .nearfield : .off
        }
        set {
            defaults.set(newValue.rawValue, forKey: spatialModeKey)
        }
    }

    var isWideEnvelopmentEnabled: Bool {
        get {
            defaults.bool(forKey: wideEnvelopmentKey)
        }
        set {
            defaults.set(newValue, forKey: wideEnvelopmentKey)
        }
    }
}
