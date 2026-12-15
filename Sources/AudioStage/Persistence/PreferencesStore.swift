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

enum AtmosMode: String, Sendable, CaseIterable {
    case eqOnly
    case fullPassthrough
    case fullProcessing

    var rawIndex: Int {
        switch self {
        case .eqOnly: return 0
        case .fullPassthrough: return 1
        case .fullProcessing: return 2
        }
    }

    init(rawIndex: Int) {
        switch rawIndex {
        case 1: self = .fullPassthrough
        case 2: self = .fullProcessing
        default: self = .eqOnly
        }
    }

    var menuTitle: String {
        switch self {
        case .eqOnly: return "EQ Only"
        case .fullPassthrough: return "Full Passthrough"
        case .fullProcessing: return "Full Processing"
        }
    }
}

enum AudioSourceMode: String, Sendable, Equatable {
    case allSystemAudio
    case selectedApps
}

@MainActor
final class PreferencesStore {
    private let defaults: UserDefaults

    private let enabledDevicesKey = "AudioStage.enabledDeviceUIDs"
    private let autoSampleRateKey = "AudioStage.autoSampleRateEnabled"
    private let atmosModeKey = "AudioStage.atmosMode"
    private let autoStandbyKey = "AudioStage.autoStandbyEnabled"
    private let sourceModeKey = "AudioStage.sourceMode"
    private let excludeCallsKey = "AudioStage.excludeCallsEnabled"
    private let selectedAppsKey = "AudioStage.selectedAppBundleIDs"
    private let pluginWindowPinnedKey = "AudioStage.pluginWindowPinned"
    private let spatialModeKey = "AudioStage.spatialMode"
    private let wideEnvelopmentKey = "AudioStage.wideEnvelopmentEnabled"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Allowlist of output device UIDs where processing takeover is enabled.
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

    var sourceMode: AudioSourceMode {
        get {
            if let raw = defaults.string(forKey: sourceModeKey),
               let parsed = AudioSourceMode(rawValue: raw)
            {
                return parsed
            }
            return .allSystemAudio
        }
        set {
            defaults.set(newValue.rawValue, forKey: sourceModeKey)
        }
    }

    var isExcludeCallsEnabled: Bool {
        get {
            if defaults.object(forKey: excludeCallsKey) == nil {
                return true
            }
            return defaults.bool(forKey: excludeCallsKey)
        }
        set {
            defaults.set(newValue, forKey: excludeCallsKey)
        }
    }

    var selectedAppBundleIDs: Set<String> {
        get {
            if defaults.object(forKey: selectedAppsKey) == nil {
                return ["com.apple.Music"]
            }
            return Set(defaults.stringArray(forKey: selectedAppsKey) ?? [])
        }
        set {
            defaults.set(Array(newValue).sorted(), forKey: selectedAppsKey)
        }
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

    var atmosMode: AtmosMode {
        get {
            if let raw = defaults.string(forKey: atmosModeKey),
               let parsed = AtmosMode(rawValue: raw)
            {
                return parsed
            }
            return .eqOnly
        }
        set {
            defaults.set(newValue.rawValue, forKey: atmosModeKey)
        }
    }

    var isAutoStandbyEnabled: Bool {
        get {
            if defaults.object(forKey: autoStandbyKey) == nil {
                return true
            }
            return defaults.bool(forKey: autoStandbyKey)
        }
        set {
            defaults.set(newValue, forKey: autoStandbyKey)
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
            return .off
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
