import CoreAudio
import Foundation

@MainActor
final class AggregateDeviceManager {
    private(set) var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown

    func createAggregateDevice(outputDeviceUID: String, tapUID: String) throws -> AudioDeviceID {
        destroyAggregateDevice()

        let aggregateUID = "io.github.formlesselephant.MusicAUHost.aggregate.\(UUID().uuidString)"
        let subDeviceDict: [String: Any] = [
            kAudioSubDeviceUIDKey: outputDeviceUID
        ]
        let tapDict: [String: Any] = [
            kAudioSubTapUIDKey: tapUID,
            kAudioSubTapDriftCompensationKey: true
        ]

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MusicAUHost Aggregate",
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

    func destroyAggregateDevice() {
        guard aggregateDeviceID != kAudioObjectUnknown else { return }
        _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
        aggregateDeviceID = kAudioObjectUnknown
    }
}
