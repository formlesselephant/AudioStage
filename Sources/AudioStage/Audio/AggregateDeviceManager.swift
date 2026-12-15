import CoreAudio
import Foundation

@MainActor
final class AggregateDeviceManager {
    private(set) var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown

    func createAggregateDevice(outputDeviceUID: String, tapUID: String) throws -> AudioDeviceID {
        destroyAggregateDevice()

        let aggregateUID = "io.github.formlesselephant.AudioStage.aggregate.\(UUID().uuidString)"
        let subDeviceDict: [String: Any] = [
            kAudioSubDeviceUIDKey: outputDeviceUID
        ]
        let tapDict: [String: Any] = [
            kAudioSubTapUIDKey: tapUID,
            kAudioSubTapDriftCompensationKey: true
        ]

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AudioStage Aggregate",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceClockDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceSubDeviceListKey: [subDeviceDict],
            kAudioAggregateDeviceTapListKey: [tapDict]
        ]

        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            throw CoreAudioError.osStatus(status, "AudioHardwareCreateAggregateDevice")
        }

        aggregateDeviceID = deviceID
        return deviceID
    }

    /// Creates a private Aggregate Device combining `physicalOutputUID` (Main Sub-Device & Clock)
    /// with an 8+ channel virtual receiver input (`virtualInputUID`, e.g. `BlackHole 16ch`) with
    /// hardware drift compensation enabled. Validated in Test 3 (>94.8 dB 8-channel isolation).
    func createVirtualReceiverAggregateDevice(
        physicalOutputUID: String,
        virtualInputUID: String
    ) throws -> AudioDeviceID {
        destroyAggregateDevice()

        let aggregateUID = "io.github.formlesselephant.AudioStage.aggregate.\(UUID().uuidString)"
        let physicalDict: [String: Any] = [
            kAudioSubDeviceUIDKey: physicalOutputUID
        ]
        let virtualDict: [String: Any] = [
            kAudioSubDeviceUIDKey: virtualInputUID,
            kAudioSubDeviceDriftCompensationKey: true
        ]

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AudioStage Cinema Aggregate",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: physicalOutputUID,
            kAudioAggregateDeviceClockDeviceKey: physicalOutputUID,
            kAudioAggregateDeviceSubDeviceListKey: [physicalDict, virtualDict]
        ]

        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            throw CoreAudioError.osStatus(status, "AudioHardwareCreateAggregateDevice (Cinema 7.1)")
        }

        aggregateDeviceID = deviceID
        return deviceID
    }

    func destroyAggregateDevice() {
        guard aggregateDeviceID != kAudioObjectUnknown else { return }
        _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
        aggregateDeviceID = kAudioObjectUnknown
    }
}
