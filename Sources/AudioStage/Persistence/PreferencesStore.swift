import Foundation

enum SpatialMode: String, Sendable, CaseIterable {
    case off
    case nearfield
    case surround714

    static func stored(_ raw: String) -> SpatialMode? {
        isLegacy(raw) ? .surround714 : SpatialMode(rawValue: raw)
    }

    static func isLegacy(_ raw: String) -> Bool {
        raw == "surround4" || raw == "surround6"
    }

    var rawIndex: UInt8 {
        switch self {
        case .off: return 0
        case .nearfield: return 1
        case .surround714: return 2
        }
    }

    var usesNearfieldFront: Bool {
        self != .off
    }

    var isSurround: Bool { self == .surround714 }

    var menuTitle: String {
        switch self {
        case .off: return "Off"
        case .nearfield: return "Nearfield"
        case .surround714: return "Surround 7.1.4"
        }
    }
}

enum SurroundSound: String, Codable, Sendable {
    case focused, spacious
}

// A new, optional field must not make an older device profile or preset unreadable.
extension KeyedDecodingContainer {
    func decode(_ type: SurroundSound.Type, forKey key: Key) throws -> SurroundSound {
        guard let value = try? decode(String.self, forKey: key) else { return .focused }
        return SurroundSound(rawValue: value) ?? .focused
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
        case .eqOnly: return "Plugin Only"
        case .fullPassthrough: return "Full Passthrough"
        case .fullProcessing: return "Full Processing"
        }
    }
}

enum AudioSourceMode: String, Sendable, Equatable {
    case allSystemAudio
    case selectedApps
    case atmos714
}

/// The steps that versions before 3.10 can store. The slider value is kept next to the
/// closest step, so an older version still opens the profile.
enum AtmosGainPreset: String, Sendable, CaseIterable {
    case minus6
    case minus4
    case minus2
    case zero
    case plus2
    case plus4

    var decibels: Float {
        switch self {
        case .minus6: return -6.0
        case .minus4: return -4.0
        case .minus2: return -2.0
        case .zero: return 0.0
        case .plus2: return 2.0
        case .plus4: return 4.0
        }
    }

    init(closestTo db: Float) {
        self = Self.allCases.min { abs($0.decibels - db) < abs($1.decibels - db) } ?? .zero
    }

    /// The exact value counts only while it still belongs to this step. An older version
    /// changes the step alone.
    func resolved(_ exact: Float?) -> Float {
        guard let exact, exact.isFinite, Self(closestTo: exact) == self else { return decibels }
        return PreferencesStore.clampAtmosGainDB(exact)
    }
}

/// Complete per-output-device audio profile persisted per device UID.
struct DeviceAudioProfile: Codable, Sendable, Equatable {
    var selectedPluginID: String?
    var spatialModeRaw: String
    var surroundSound: SurroundSound = .focused
    var isCenterFocusEnabled: Bool
    var movingSpeakers: Bool? = nil
    var musicBRIRFilename: String?
    var atmosBRIRFilename: String?
    var musicBRIRRoomTailRaw: String
    var atmosBRIRRoomTailRaw: String
    var atmosGainRaw: String
    var outputGainDB: Float
    var atmosGainExactDB: Float? = nil

    fileprivate var hasSupportedEnumValues: Bool {
        SpatialMode.stored(spatialModeRaw) != nil &&
            BRIRRoomTail(rawValue: musicBRIRRoomTailRaw) != nil &&
            BRIRRoomTail(rawValue: atmosBRIRRoomTailRaw) != nil &&
            AtmosGainPreset(rawValue: atmosGainRaw) != nil
    }

    var spatialMode: SpatialMode {
        SpatialMode.stored(spatialModeRaw) ?? .off
    }

    var musicBRIRRoomTail: BRIRRoomTail {
        BRIRRoomTail(rawValue: musicBRIRRoomTailRaw) ?? .control
    }

    var atmosBRIRRoomTail: BRIRRoomTail {
        BRIRRoomTail(rawValue: atmosBRIRRoomTailRaw) ?? .full
    }

    var atmosGainDB: Float {
        (AtmosGainPreset(rawValue: atmosGainRaw) ?? .zero).resolved(atmosGainExactDB)
    }
}

/// Only `missing` permits initializing a new record. `unresolved` is an
/// unassigned AU original, not a factory state.
enum StoreRead<Value> {
    case missing
    case value(Value)
    case invalid
    case failed
    case unresolved

    var storedValue: Value? {
        guard case let .value(value) = self else { return nil }
        return value
    }

    func flatMap<T>(_ transform: (Value) -> StoreRead<T>) -> StoreRead<T> {
        switch self {
        case let .value(value): transform(value)
        case .missing: .missing
        case .invalid: .invalid
        case .failed: .failed
        case .unresolved: .unresolved
        }
    }
}

@MainActor
protocol StoreValues: AnyObject {
    func object(forKey key: String) -> Any?
    func data(forKey key: String) -> Data?
    func string(forKey key: String) -> String?
    func stringArray(forKey key: String) -> [String]?
    func bool(forKey key: String) -> Bool
    func float(forKey key: String) -> Float
    func set(_ value: Any?, forKey key: String)
    func set(_ value: Bool, forKey key: String)
    func set(_ value: Float, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: StoreValues {}

extension StoreValues {
    func readData(forKey key: String) -> StoreRead<Data> {
        guard let raw = object(forKey: key) else { return .missing }
        guard let bytes = raw as? Data else { return .invalid }
        guard data(forKey: key) == bytes else { return .failed }
        return .value(bytes)
    }
}

@MainActor
final class PreferencesStore {
    static let outputGainRange: ClosedRange<Float> = -12.0...12.0
    nonisolated static let atmosGainRange: ClosedRange<Float> = -6.0...10.0
    private let initializationCeiling: Float
    // Volatile only: a persisted UID cannot authorize a new physical attachment.
    private var protectedUID: String?
    private var protectedID: UInt32?
    private var verifiedLevels: [UInt32: Float] = [:]
    var hasVerifiedLevels: Bool { !verifiedLevels.isEmpty }
    private(set) var volumeSession: UInt64 = 2
    private(set) var needsFirstSignalCheck = true

    private let defaults: any StoreValues

    private let enabledDevicesKey = "AudioStage.enabledDeviceUIDs"
    private let knownDevicesKey = "AudioStage.knownDeviceUIDs"
    private let autoSampleRateKey = "AudioStage.autoSampleRateEnabled"
    private let atmosModeKey = "AudioStage.atmosMode"
    private let autoStandbyKey = "AudioStage.autoStandbyEnabled"
    private let sourceModeKey = "AudioStage.sourceMode"
    private let excludeCallsKey = "AudioStage.excludeCallsEnabled"
    private let selectedAppsKey = "AudioStage.selectedAppBundleIDs"
    private let pluginWindowPinnedKey = "AudioStage.pluginWindowPinned"
    private let signalMonitorPinnedKey = "AudioStage.signalMonitorPinned"
    private let signalMonitorSoundFieldKey = "AudioStage.signalMonitorSoundField"
    private let signalMonitorTopViewKey = "AudioStage.signalMonitorTopView"
    private let stageOptionsKey = "AudioStage.showsStageOptions"
    private let spatialModeKey = "AudioStage.spatialMode"
    private let surroundSoundKey = "AudioStage.surroundSound"
    private let centerFocusKey = "AudioStage.centerFocusEnabled"
    private let musicBRIRFilenameKey = "AudioStage.musicBRIRFilename"
    private let atmosBRIRFilenameKey = "AudioStage.atmosBRIRFilename"
    private let legacyBRIRRoomTailKey = "AudioStage.brirRoomTail"
    private let musicBRIRRoomTailKey = "AudioStage.musicBRIRRoomTail"
    private let atmosBRIRRoomTailKey = "AudioStage.atmosBRIRRoomTail"
    private let brirAutoLevelKey = "AudioStage.brirAutoLevelEnabled"
    private let atmosGainKey = "AudioStage.atmosGainV2"
    private let atmosGainExactKey = "AudioStage.atmosGainExactDB"
    private let outputGainDBKey = "AudioStage.outputGainDBV2"
    private let autoClipGuardKey = "AudioStage.autoClipGuardEnabled"
    private let deviceProfilesKey = "AudioStage.deviceProfilesV2"
    private let presetLinksKey = "AudioStage.presetLinksV1"

    convenience init(defaults: UserDefaults = .standard, initializationCeiling: Float = 0.66) {
        self.init(values: defaults, initializationCeiling: initializationCeiling)
    }

    init(values: any StoreValues, initializationCeiling: Float = 0.66) {
        precondition((0...0.66).contains(initializationCeiling))
        self.initializationCeiling = initializationCeiling
        self.defaults = values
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
            // Finish legacy migration before the very first new device enters the allowlist.
            _ = knownDeviceUIDs
            set.insert(deviceUID)
        } else {
            set.remove(deviceUID)
            if protectedUID == deviceUID { endVolumeSession() }
        }
        enabledDeviceUIDs = set
    }

    /// Devices whose first-takeover volume check has completed, including migrated profiles.
    var knownDeviceUIDs: Set<String> {
        get {
            if let saved = defaults.stringArray(forKey: knownDevicesKey) {
                return Set(saved)
            }
            // Historical profile metadata only, never a playback authorization.
            let seeded = enabledDeviceUIDs.union((profileSnapshot().storedValue?.profiles ?? [:]).keys)
            // An empty snapshot is meaningful: never seed from a later, unverified takeover.
            defaults.set(Array(seeded).sorted(), forKey: knownDevicesKey)
            return seeded
        }
        set {
            defaults.set(Array(newValue).sorted(), forKey: knownDevicesKey)
        }
    }

    func isDeviceKnown(_ deviceUID: String) -> Bool {
        knownDeviceUIDs.contains(deviceUID)
    }

    func endVolumeSession() {
        protectedUID = nil
        protectedID = nil
        verifiedLevels.removeAll()
        volumeSession &+= 2
        needsFirstSignalCheck = true
    }

    func ownsVolumeSession(_ controls: OutputControls) -> Bool {
        protectedID == controls.id && protectedUID == controls.uid && isDeviceEnabled(controls.uid)
    }

    @discardableResult func checkFirstTakeover(_ controls: OutputControls) -> Bool {
        guard isDeviceEnabled(controls.uid) else { return false }
        if !ownsVolumeSession(controls) {
            endVolumeSession()
            protectedUID = controls.uid
            protectedID = controls.id
        }
        guard needsFirstSignalCheck, verifiedLevels.isEmpty else { return true }
        return verifyVolume(controls, session: volumeSession)
    }

    func verifyVolume(_ controls: OutputControls, session: UInt64) -> Bool {
        guard session == volumeSession, ownsVolumeSession(controls), needsFirstSignalCheck,
              let levels = controls.protect(ceiling: initializationCeiling, previous: verifiedLevels) else { return false }
        verifiedLevels = levels
        if !isDeviceKnown(controls.uid) { markDeviceKnown(controls.uid) }
        return true
    }

    func finishVolumeSessionCheck(_ session: UInt64, explicitlyAllowed: Bool = false) {
        guard session == volumeSession, explicitlyAllowed || !verifiedLevels.isEmpty else { return }
        needsFirstSignalCheck = false
    }

    func markDeviceKnown(_ deviceUID: String) {
        guard !deviceUID.isEmpty else { return }
        var set = knownDeviceUIDs
        if set.insert(deviceUID).inserted {
            knownDeviceUIDs = set
        }
    }

    var sourceMode: AudioSourceMode {
        get {
            if let raw = defaults.string(forKey: sourceModeKey) {
                if raw == "cinema71" {
                    return .atmos714
                }
                if let parsed = AudioSourceMode(rawValue: raw) {
                    return parsed
                }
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
            sourceMode != .atmos714 && defaults.bool(forKey: autoSampleRateKey)
        }
        set {
            guard sourceMode != .atmos714 else { return }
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

    var showsSoundField: Bool {
        get { defaults.object(forKey: signalMonitorSoundFieldKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: signalMonitorSoundFieldKey) }
    }

    var showsMonitorTopView: Bool {
        get { defaults.bool(forKey: signalMonitorTopViewKey) }
        set { defaults.set(newValue, forKey: signalMonitorTopViewKey) }
    }

    private let pluginNamesKey = "AudioStage.pluginNames"

    /// Kept so that an uninstalled plugin can still be named.
    func pluginName(for id: String) -> String? {
        (defaults.object(forKey: pluginNamesKey) as? [String: String])?[id]
    }

    func rememberPluginName(_ name: String, for id: String) {
        var names = defaults.object(forKey: pluginNamesKey) as? [String: String] ?? [:]
        guard names[id] != name else { return }
        names[id] = name
        defaults.set(names, forKey: pluginNamesKey)
    }

    var showsStageOptions: Bool {
        get { defaults.bool(forKey: stageOptionsKey) }
        set { defaults.set(newValue, forKey: stageOptionsKey) }
    }

    var isSignalMonitorPinned: Bool {
        get {
            if defaults.object(forKey: signalMonitorPinnedKey) == nil {
                return true
            }
            return defaults.bool(forKey: signalMonitorPinnedKey)
        }
        set {
            defaults.set(newValue, forKey: signalMonitorPinnedKey)
        }
    }

    var spatialMode: SpatialMode {
        get {
            if let raw = defaults.string(forKey: spatialModeKey),
               let parsed = SpatialMode.stored(raw)
            {
                return parsed
            }
            return .off
        }
        set {
            defaults.set(newValue.rawValue, forKey: spatialModeKey)
        }
    }

    var surroundSound: SurroundSound {
        get {
            if SpatialMode.isLegacy(defaults.string(forKey: spatialModeKey) ?? "") { return .focused }
            return SurroundSound(rawValue: defaults.string(forKey: surroundSoundKey) ?? "") ?? .focused
        }
        set {
            if SpatialMode.isLegacy(defaults.string(forKey: spatialModeKey) ?? "") { spatialMode = .surround714 }
            defaults.set(newValue.rawValue, forKey: surroundSoundKey)
        }
    }

    /// Opt in to gentle Mid steering. Missing preferences are Off; saved choices remain authoritative.
    var movingSpeakers: Bool {
        get { defaults.bool(forKey: "AudioStage.movingSpeakers") }
        set { defaults.set(newValue, forKey: "AudioStage.movingSpeakers") }
    }

    var isCenterFocusEnabled: Bool {
        get { defaults.bool(forKey: centerFocusKey) }
        set {
            defaults.set(newValue, forKey: centerFocusKey)
        }
    }

    /// Independent BRIR preset memory for Stereo / Music modes (`All System Audio` / `Selected Apps`).
    /// `nil` means Built-in BS2B + Apple HRTFHQ engine.
    var musicBRIRFilename: String? {
        get {
            let val = defaults.string(forKey: musicBRIRFilenameKey)
            return (val?.isEmpty == false) ? val : nil
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: musicBRIRFilenameKey)
            } else {
                defaults.removeObject(forKey: musicBRIRFilenameKey)
            }
        }
    }

    /// Independent BRIR preset memory for `Atmos 7.1.4` virtual receiver mode.
    /// `nil` means Built-in 12-channel Hybrid HRTF engine.
    var atmosBRIRFilename: String? {
        get {
            let val = defaults.string(forKey: atmosBRIRFilenameKey)
            return (val?.isEmpty == false) ? val : nil
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: atmosBRIRFilenameKey)
            } else {
                defaults.removeObject(forKey: atmosBRIRFilenameKey)
            }
        }
    }

    /// Independent Room Tail tier for Stereo / Music BRIR engine (default `Medium · 220 ms`).
    var musicBRIRRoomTail: BRIRRoomTail {
        get {
            if let raw = defaults.string(forKey: musicBRIRRoomTailKey),
               let parsed = BRIRRoomTail(rawValue: raw)
            {
                return parsed
            }
            if let legacy = defaults.string(forKey: legacyBRIRRoomTailKey),
               let parsed = BRIRRoomTail(rawValue: legacy)
            {
                return parsed
            }
            return .control
        }
        set {
            defaults.set(newValue.rawValue, forKey: musicBRIRRoomTailKey)
        }
    }

    /// Independent Room Tail tier for Atmos 7.1.4 BRIR engine (default `Full · 1.0 s`).
    var atmosBRIRRoomTail: BRIRRoomTail {
        get {
            if let raw = defaults.string(forKey: atmosBRIRRoomTailKey),
               let parsed = BRIRRoomTail(rawValue: raw)
            {
                return parsed
            }
            return .full
        }
        set {
            defaults.set(newValue.rawValue, forKey: atmosBRIRRoomTailKey)
        }
    }

    var isBRIRAutoLevelEnabled: Bool {
        get {
            if defaults.object(forKey: brirAutoLevelKey) == nil {
                return true
            }
            return defaults.bool(forKey: brirAutoLevelKey)
        }
        set {
            defaults.set(newValue, forKey: brirAutoLevelKey)
        }
    }

    var atmosGainDB: Float {
        get {
            let step = defaults.string(forKey: atmosGainKey).flatMap(AtmosGainPreset.init(rawValue:)) ?? .zero
            return step.resolved(defaults.object(forKey: atmosGainExactKey) == nil ? nil : defaults.float(forKey: atmosGainExactKey))
        }
        set {
            let clamped = Self.clampAtmosGainDB(newValue)
            defaults.set(AtmosGainPreset(closestTo: clamped).rawValue, forKey: atmosGainKey)
            defaults.set(clamped, forKey: atmosGainExactKey)
        }
    }

    /// Static Wet-chain Output Gain in dB (`0.0 dB` = bit-perfect bypass).
    var outputGainDB: Float {
        get {
            guard defaults.object(forKey: outputGainDBKey) != nil else { return 0.0 }
            let raw = defaults.float(forKey: outputGainDBKey)
            guard raw.isFinite else { return 0.0 }
            return Self.clampOutputGainDB(raw)
        }
        set {
            let clamped = Self.clampOutputGainDB(newValue)
            defaults.set(clamped, forKey: outputGainDBKey)
        }
    }

    /// Automatically trims positive Output Gain down toward 0.0 dB when sustained limiting (> 1.5 dB GR) occurs.
    var isAutoClipGuardEnabled: Bool {
        get {
            if defaults.object(forKey: autoClipGuardKey) == nil {
                return true
            }
            return defaults.bool(forKey: autoClipGuardKey)
        }
        set {
            defaults.set(newValue, forKey: autoClipGuardKey)
        }
    }

    static func clampOutputGainDB(_ db: Float) -> Float { clamp(db, to: outputGainRange) }
    nonisolated static func clampAtmosGainDB(_ db: Float) -> Float { clamp(db, to: atmosGainRange) }

    private nonisolated static func clamp(_ db: Float, to range: ClosedRange<Float>) -> Float {
        guard db.isFinite else { return 0.0 }
        let rounded = (db * 10.0).rounded() / 10.0
        let clamped = min(max(rounded, range.lowerBound), range.upperBound)
        return abs(clamped) < 0.05 ? 0.0 : clamped
    }

    static func linearGain(fromDB db: Float) -> Float {
        let clamped = clampOutputGainDB(db)
        if clamped == 0.0 { return 1.0 }
        return powf(10.0, clamped / 20.0)
    }

    static func formattedOutputGainDB(_ db: Float) -> String {
        let clamped = clampOutputGainDB(db)
        if clamped == 0.0 {
            return "0.0 dB"
        }
        return String(format: "%+.1f dB", clamped)
    }

    // MARK: - Headphone Preset Links

    /// Nil also covers a DAC that was set up before presets existed.
    func presetLink(for deviceUID: String) -> PresetLink? { presetLinks()[deviceUID] }

    func setPresetLink(_ link: PresetLink, for deviceUID: String) {
        guard !deviceUID.isEmpty else { return }
        var links = presetLinks()
        guard links[deviceUID] != link else { return }
        links[deviceUID] = link
        if let data = try? JSONEncoder().encode(links) { defaults.set(data, forKey: presetLinksKey) }
    }

    private func presetLinks() -> [String: PresetLink] {
        defaults.data(forKey: presetLinksKey).flatMap { try? JSONDecoder().decode([String: PresetLink].self, from: $0) } ?? [:]
    }

    // MARK: - Per-Device Audio Profiles

    /// Returns only profiles this version can apply.
    func readDeviceProfiles() -> StoreRead<[String: DeviceAudioProfile]> {
        profileSnapshot().flatMap { .value($0.profiles.filter { $0.value.hasSupportedEnumValues }) }
    }

    func readDeviceProfile(for deviceUID: String) -> StoreRead<DeviceAudioProfile> {
        guard !deviceUID.isEmpty else { return .invalid }
        return profileSnapshot().flatMap { snapshot in
            guard let profile = snapshot.profiles[deviceUID] else { return .missing }
            return profile.hasSupportedEnumValues ? .value(profile) : .invalid
        }
    }

    func deviceProfile(for deviceUID: String) -> DeviceAudioProfile? {
        readDeviceProfile(for: deviceUID).storedValue
    }

    private func profileSnapshot() -> StoreRead<(bytes: Data, profiles: [String: DeviceAudioProfile])> {
        defaults.readData(forKey: deviceProfilesKey).flatMap { data in
            guard var profiles = try? JSONDecoder().decode([String: DeviceAudioProfile].self, from: data)
            else { return .invalid }
            for (uid, profile) in profiles where SpatialMode.isLegacy(profile.spatialModeRaw) {
                profiles[uid]?.spatialModeRaw = SpatialMode.surround714.rawValue
                profiles[uid]?.surroundSound = .focused
            }
            return .value((data, profiles))
        }
    }

    @discardableResult
    func saveDeviceProfile(_ profile: DeviceAudioProfile, for deviceUID: String) -> Bool {
        guard !deviceUID.isEmpty, profile.hasSupportedEnumValues else { return false }
        var table: [String: [String: Any]]
        switch profileSnapshot() {
        case .missing:
            table = [:]
        case let .value(snapshot):
            // An existing unsupported record is not a missing profile we can replace.
            if let existing = snapshot.profiles[deviceUID], !existing.hasSupportedEnumValues { return false }
            guard let raw = try? JSONSerialization.jsonObject(with: snapshot.bytes) as? [String: [String: Any]]
            else { return false }
            table = raw
        case .invalid, .failed, .unresolved:
            return false
        }

        // Replace known fields only. Synthesized Codable omits nil optionals;
        // remove their old values without discarding extensions on this UID.
        guard let bytes = try? JSONEncoder().encode(profile),
              let fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
        else { return false }
        var item = table[deviceUID] ?? [:]
        for key in ["selectedPluginID", "musicBRIRFilename", "atmosBRIRFilename"] {
            item.removeValue(forKey: key)
        }
        item.merge(fields) { _, new in new }
        table[deviceUID] = item
        guard let data = try? JSONSerialization.data(withJSONObject: table) else { return false }
        defaults.set(data, forKey: deviceProfilesKey)
        return defaults.data(forKey: deviceProfilesKey) == data
    }

    func currentSettingsProfile(selectedPluginID: String?) -> DeviceAudioProfile {
        DeviceAudioProfile(
            selectedPluginID: selectedPluginID,
            spatialModeRaw: spatialMode.rawValue,
            surroundSound: surroundSound,
            isCenterFocusEnabled: isCenterFocusEnabled,
            movingSpeakers: movingSpeakers ? true : nil,
            musicBRIRFilename: musicBRIRFilename,
            atmosBRIRFilename: atmosBRIRFilename,
            musicBRIRRoomTailRaw: musicBRIRRoomTail.rawValue,
            atmosBRIRRoomTailRaw: atmosBRIRRoomTail.rawValue,
            atmosGainRaw: AtmosGainPreset(closestTo: atmosGainDB).rawValue,
            outputGainDB: outputGainDB,
            atmosGainExactDB: atmosGainDB
        )
    }

    func applyDeviceProfileToActivePreferences(_ profile: DeviceAudioProfile) {
        guard profile.hasSupportedEnumValues else { return }
        spatialMode = profile.spatialMode
        surroundSound = profile.surroundSound
        isCenterFocusEnabled = profile.isCenterFocusEnabled
        movingSpeakers = profile.movingSpeakers ?? false
        musicBRIRFilename = profile.musicBRIRFilename
        atmosBRIRFilename = profile.atmosBRIRFilename
        musicBRIRRoomTail = profile.musicBRIRRoomTail
        atmosBRIRRoomTail = profile.atmosBRIRRoomTail
        atmosGainDB = profile.atmosGainDB
        outputGainDB = profile.outputGainDB
    }

    func activeBRIRFilename(for sourceMode: AudioSourceMode) -> String? {
        sourceMode == .atmos714 ? atmosBRIRFilename : musicBRIRFilename
    }

    func setActiveBRIRFilename(_ filename: String?, for sourceMode: AudioSourceMode) {
        if sourceMode == .atmos714 {
            atmosBRIRFilename = filename
        } else {
            musicBRIRFilename = filename
        }
    }
}
