import CoreAudio

/// Control-thread only. An absent property is different from a failed read of an existing one.
protocol OutputControlIO {
    func uid(_ device: AudioDeviceID) -> String?
    func has(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool
    func writable(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool
    func read(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Float?
    func write(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32, _ value: Float) -> Bool
}

enum OutputControl: CaseIterable {
    case volume, mute

    var selector: AudioObjectPropertySelector {
        self == .volume ? kAudioDevicePropertyVolumeScalar : kAudioDevicePropertyMute
    }
}

struct HALOutputControlIO: OutputControlIO {
    func uid(_ device: AudioDeviceID) -> String? { try? CoreAudioHelpers.getDeviceUID(device) }

    private func address(_ control: OutputControl, _ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: control.selector, mScope: kAudioObjectPropertyScopeOutput, mElement: element)
    }

    func has(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
        var property = address(control, element)
        return AudioObjectHasProperty(device, &property)
    }

    func writable(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
        var property = address(control, element)
        var flag = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(device, &property, &flag) == noErr && flag.boolValue
    }

    func read(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Float? {
        var property = address(control, element)
        var bits: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: bits))
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &bits) == noErr, size == 4 else { return nil }
        return control == .mute ? (bits == 0 ? 0 : 1) : Float(bitPattern: bits)
    }

    func write(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32, _ value: Float) -> Bool {
        var property = address(control, element)
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &property, &writable) == noErr, writable.boolValue else { return false }
        var bits: UInt32 = control == .mute ? (value == 0 ? 0 : 1) : value.bitPattern
        return AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: bits)), &bits) == noErr
    }
}

struct OutputControls {
    let id: AudioDeviceID
    let uid: String
    var io: any OutputControlIO = HALOutputControlIO()

    private var valid: Bool { id != kAudioObjectUnknown && !uid.isEmpty && io.uid(id) == uid }

    private func elements(_ control: OutputControl) -> [UInt32] {
        if io.has(id, control, kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter { io.has(id, control, $0) }
    }

    /// Seed a single virtual slider conservatively, never with a fabricated default.
    func value(_ control: OutputControl) -> Float? {
        guard valid else { return nil }
        var result: Float?
        for element in elements(control) {
            guard let value = io.read(id, control, element), (0...1).contains(value) else { return nil }
            result = control == .volume ? min(result ?? 1, value) : max(result ?? 0, value)
        }
        return result
    }

    /// Devices store decibels, so a level reads back slightly off, e.g. 0.375 as 0.37500003.
    /// That is the same level. Writing it again changes nothing and must not count as a failure.
    static func same(_ a: Float, _ b: Float) -> Bool { abs(a - b) <= 0.001 }

    /// False for a fixed-level DAC, whose loudness is set on the hardware.
    var hasVolume: Bool { elements(.volume).contains { io.writable(id, .volume, $0) } }

    var hasMute: Bool { [UInt32(0), 1, 2].contains { io.has(id, .mute, $0) } }

    /// Never use an average to authorize playback; one channel can still be at full volume.
    func levels() -> [UInt32: Float]? {
        guard valid else { return nil }
        let channels = elements(.volume)
        guard channels == [0] || channels == [1, 2] else { return nil }
        var result: [UInt32: Float] = [:]
        for element in channels {
            guard io.writable(id, .volume, element), let level = io.read(id, .volume, element), (0...1).contains(level) else { return nil }
            result[element] = level
        }
        return valid ? result : nil
    }

    /// A rounded result is eligible only after an observed decrease. Remember the exact
    /// per-channel readback, so the first-signal check need not re-write the same step.
    func protect(ceiling: Float, previous: [UInt32: Float]) -> [UInt32: Float]? {
        guard let before = levels() else { return nil }
        var verified = before
        for (element, old) in before where old > ceiling && !Self.same(old, ceiling) && old != previous[element] {
            let target = ceiling
            guard valid, let now = io.read(id, .volume, element), now == old,
                  io.write(id, .volume, element, target), valid,
                  let actual = io.read(id, .volume, element), (0...1).contains(actual),
                  actual < old, actual <= min(0.68, ceiling + 0.02) else { return nil }
            verified[element] = actual
        }
        guard let after = levels(), after == verified else { return nil }
        return after
    }

    /// Cap each channel independently; a transient error leaves the takeover check pending.
    @discardableResult
    func apply(_ control: OutputControl, _ value: Float, ceilingOnly: Bool = false,
               reductionsOnly: Bool = false) -> Bool {
        guard valid, (0...1).contains(value) else { return false }
        if ceilingOnly {
            guard control == .volume else { return false }
            return protect(ceiling: value, previous: [:]) != nil
        }
        let channels = elements(control)
        guard !channels.isEmpty else { return false }
        var verified = true
        for element in channels {
            guard let old = io.read(id, control, element), (0...1).contains(old) else {
                verified = false
                continue
            }
            if old == value || (control == .volume && Self.same(old, value)) || (reductionsOnly && (control == .volume ? old < value : old > value)) { continue }
            guard valid, io.write(id, control, element, value),
                  let actual = io.read(id, control, element), (0...1).contains(actual),
                  actual == value || (control == .volume && actual != old &&
                    (actual - old) * (value - old) > 0 && abs(actual - value) <= 0.02) else {
                verified = false
                continue
            }
        }
        return verified && valid
    }
}

/// Ignore seed notifications and unrelated changes. In particular, a mute notification must
/// never copy a stale virtual slider to the DAC, and a volume notification must not unmute it.
struct VolumeMirror {
    private var last: [OutputControl: Float] = [:]
    // A failed readback is not proof that the device ignored the write.
    private var uncertain: Set<OutputControl> = []

    @discardableResult mutating func seed(from physical: OutputControls, to virtual: OutputControls) -> Bool {
        last.removeAll()
        uncertain.removeAll()
        var seededVolume = false
        for control in OutputControl.allCases {
            guard let value = physical.value(control), virtual.apply(control, value),
                  let actual = virtual.value(control) else { continue }
            last[control] = actual
            if control == .volume { seededVolume = abs(actual - value) <= 0.02 }
        }
        return seededVolume
    }

    mutating func changed(_ control: OutputControl, from virtual: OutputControls, to physical: OutputControls,
                          protecting: Bool = false) {
        guard let value = virtual.value(control) else { return }
        let returningToCache = value == last[control]
        guard !returningToCache || uncertain.contains(control) else { return }
        if protecting {
            // HAL notifications contain no reliable marker of user intent. Until the
            // first confirmed signal only accept reductions or explicit mute, never boosts.
            guard let current = physical.value(control),
                  control == .volume ? value < current : value == 1 else { return }
            if control == .volume {
                guard physical.protect(ceiling: min(value, 0.66), previous: [:]) != nil else {
                    uncertain.insert(control)
                    return
                }
                uncertain.remove(control)
                last[control] = value
                return
            }
        }
        if last[control] == nil {
            // Keep the slider's initial observation passive. Without a mute baseline,
            // only asserting mute is safe; cache it only after the physical check below.
            switch control {
            case .volume:
                last[control] = value
                return
            case .mute:
                guard value == 1 else { return }
            }
        }
        // A duplicate notification after a partial write may repair attenuation,
        // but must never raise a quieter channel or unmute the device.
        if physical.apply(control, value, reductionsOnly: returningToCache) {
            last[control] = value
            uncertain.remove(control)
        } else {
            uncertain.insert(control)
        }
    }
}
