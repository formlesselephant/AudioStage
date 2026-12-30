import Foundation

/// Why `pluginLoadError` was set. Plugin paths are the default; the others say so explicitly.
enum LoadCause: Equatable { case plugin, preset, route }

/// Why the pipeline itself is not running.
enum StartFailure: Equatable { case captureDenied, room, other }

/// What the app knows about the current trouble. No message text is inspected here.
struct FaultFacts {
    var running = false
    var bypassed = false
    var awaitingPlugin = false
    var outputFault = false
    var pluginName = "The plugin"
    var missingPlugin = false
    var issue: AUStateIssue? = nil
    var profile: ProfileHandoff.Cause? = nil
    var load: LoadCause? = nil
    var roomFailed = false
    var atmosFold = false
    var clockFailed = false
    /// Atmos is asked for while the output is AirPlay.
    var airPlayAtmos = false
    var start: StartFailure? = nil

    /// The render engine holds back the sound only while a needed unit is absent or unusable.
    var muted: Bool { running && !bypassed && (awaitingPlugin || outputFault) }
}

enum AutoRetryKind: Hashable { case plugin, room, save, start }

enum Fault: Equatable {
    case airPlayAtmos, clock, notSaved, settingsUnread, captureDenied, roomFailed, settingsDamaged, presetFailed, startFailed
    case pluginMissing(String)
    case pluginStopped(String)

    static func detect(_ f: FaultFacts) -> Fault? {
        if f.airPlayAtmos { return .airPlayAtmos }
        if f.clockFailed { return .clock }
        if f.issue == .saveFailed || f.profile == .write { return .notSaved }
        if f.profile == .read { return .settingsUnread }
        if f.start == .captureDenied { return .captureDenied }
        if f.start == .room { return .roomFailed }
        // Bypass is the way around plugin and room trouble, so those are not errors then.
        if !f.bypassed {
            if f.missingPlugin && f.running { return .pluginMissing(f.pluginName) }
            switch f.issue {
            case .invalid, .failed, .unresolved, .noDefault: return .settingsDamaged
            case .unknownDevice: return .startFailed
            case .saveFailed, nil: break
            }
        }
        if f.load == .preset { return .presetFailed }
        if f.load == .route { return .startFailed }
        if !f.bypassed && f.running {
            if f.load == .plugin || f.outputFault { return .pluginStopped(f.pluginName) }
            if f.roomFailed || f.atmosFold { return .roomFailed }
        }
        if f.start != nil || f.profile != nil { return .startFailed }
        return nil
    }

    func summary(muted: Bool) -> String {
        let tail = muted ? " · Muted" : ""
        return switch self {
        case .airPlayAtmos: "Atmos can't play over AirPlay"
        case .clock: "This DAC cannot run at 96, 48 or 44.1 kHz"
        case .notSaved: "Settings were not saved"
        case .settingsUnread: "Settings could not be read"
        case .captureDenied: "Audio capture is not allowed"
        case .roomFailed: "Room did not load"
        case .settingsDamaged: "Plugin settings could not be read" + tail
        case .presetFailed: "Preset did not load"
        case .startFailed: "Audio did not start"
        case .pluginMissing(let name): "\(name) is not installed" + tail
        // A rejected swap can leave the previous plugin playing.
        case .pluginStopped(let name): muted ? "\(name) stopped · Muted" : "\(name) did not load"
        }
    }

    var action: PanelAction {
        switch self {
        case .airPlayAtmos, .clock: .useStereo
        case .notSaved: .retrySave
        case .captureDenied: .openPrivacySettings
        case .roomFailed: .chooseRoom
        case .settingsDamaged, .pluginMissing: .useNoPlugin
        case .pluginStopped: .reloadPlugin
        case .settingsUnread, .presetFailed, .startFailed: .reconnect
        }
    }

    /// Only faults that trying again can cure without changing what the user asked for.
    var retry: AutoRetryKind? {
        switch self {
        case .pluginStopped: .plugin
        case .roomFailed: .room
        case .notSaved: .save
        case .startFailed: .start
        case .airPlayAtmos, .clock, .settingsUnread, .captureDenied, .settingsDamaged, .presetFailed, .pluginMissing: nil
        }
    }
}

/// One automatic attempt per kind of fault, until a success has lasted or the user acts.
struct AutoRetry {
    static let settled: Duration = .seconds(60)
    private var used: Set<AutoRetryKind> = []
    private var healthySince: ContinuousClock.Instant?

    mutating func healthy(at now: ContinuousClock.Instant) {
        if healthySince == nil { healthySince = now }
    }

    /// True at most once; the caller then makes the attempt.
    mutating func take(_ kind: AutoRetryKind?, at now: ContinuousClock.Instant) -> Bool {
        if let since = healthySince, now - since >= Self.settled { used.removeAll() }
        healthySince = nil
        guard let kind else { return false }
        return used.insert(kind).inserted
    }

    mutating func rearm() {
        used.removeAll()
        healthySince = nil
    }
}

/// Every failed start also moves the system output, which asks for another start.
/// Stop after a few, on that output only, until the user acts.
struct RestartLimit {
    static let count = 3
    static let window: Duration = .seconds(60)
    private var failures: [ContinuousClock.Instant] = []
    private var output: String?

    mutating func failed(on uid: String?, at now: ContinuousClock.Instant) {
        if uid != output { failures.removeAll() }
        output = uid
        failures.removeAll { now - $0 >= Self.window }
        failures.append(now)
    }

    /// Does not expire by itself: the output changes that follow must not start the loop again.
    func blocks(_ uid: String?) -> Bool { failures.count >= Self.count && uid == output }

    mutating func rearm() { failures.removeAll() }
}
