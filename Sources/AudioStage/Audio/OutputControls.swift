import CoreAudio

/// Control-thread only. An absent property is different from a failed read of an existing one.
protocol OutputControlIO {
    func uid(_ device: AudioDeviceID) -> String?
    func has(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool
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

    /// Cap each channel independently; a transient error leaves the first-takeover check pending.
    @discardableResult
    func apply(_ control: OutputControl, _ value: Float, ceilingOnly: Bool = false) -> Bool {
        guard valid, (0...1).contains(value) else { return false }
        let channels = elements(control)
        guard !channels.isEmpty else { return false }
        var verified = true
        for element in channels {
            guard let old = io.read(id, control, element), (0...1).contains(old) else {
                verified = false
                continue
            }
            if old == value || (ceilingOnly && old < value) { continue }
            guard valid, io.write(id, control, element, value),
                  let actual = io.read(id, control, element), (0...1).contains(actual),
                  ceilingOnly ? actual <= value : abs(actual - value) < 0.0001 else {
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

    mutating func seed(from physical: OutputControls, to virtual: OutputControls) {
        last.removeAll()
        for control in OutputControl.allCases {
            if let value = physical.value(control) { virtual.apply(control, value) }
            last[control] = virtual.value(control)
        }
    }

    mutating func changed(_ control: OutputControl, from virtual: OutputControls, to physical: OutputControls) {
        guard let value = virtual.value(control), value != last[control] else { return }
        guard last[control] != nil else { last[control] = value; return }
        if physical.apply(control, value) { last[control] = value }
    }
}
