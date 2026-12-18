import CoreAudio
import Foundation

@MainActor
final class AggregateDeviceManager {
    private(set) var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown

    func createAggregateDevice(outputDeviceUID: String, tapUID: String) throws -> AudioDeviceID {
        let destroyStatus = destroyAggregateDevice()
        guard destroyStatus == noErr else { throw CoreAudioError.osStatus(destroyStatus, "AudioHardwareDestroyAggregateDevice") }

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

    @discardableResult func destroyAggregateDevice() -> OSStatus {
        guard aggregateDeviceID != kAudioObjectUnknown else { return noErr }
        let status = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
        guard status == noErr || status == kAudioHardwareBadDeviceError || status == kAudioHardwareBadObjectError else { return status }
        aggregateDeviceID = kAudioObjectUnknown
        return noErr
    }
}
