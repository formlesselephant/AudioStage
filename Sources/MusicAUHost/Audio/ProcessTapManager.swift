import CoreAudio
import Foundation

@MainActor
final class ProcessTapManager {
    private(set) var tapID: AudioObjectID = kAudioObjectUnknown
    private(set) var tapUID: String?
    private(set) var tappedProcessObjectID: AudioObjectID?

    /// Returns the existing live tap if it is already muting and tapping the exact same process.
    func reusableTap(for processObjectID: AudioObjectID) -> (tapID: AudioObjectID, tapUID: String)? {
        guard tapID != kAudioObjectUnknown,
              let uid = tapUID,
              tappedProcessObjectID == processObjectID
        else {
            return nil
        }
        return (tapID, uid)
    }

    func createTap(for processObjectID: AudioObjectID) throws -> (tapID: AudioObjectID, tapUID: String) {
        destroyTap()

        let description = CATapDescription(stereoMixdownOfProcesses: [processObjectID])
        description.name = "MusicAUHost Tap"
        description.isPrivate = true
        // Use `.muted` rather than `.mutedWhenTapped` so stopping the Aggregate Device IOProc
        // during a DAC sample-rate change or AU swap never leaks a raw burst of un-EQ'd audio
        // to the hardware output. Core Audio automatically removes the muter on destroyTap()
        // or process termination.
        description.muteBehavior = .muted

        var createdTapID: AudioObjectID = kAudioObjectUnknown
        let status = AudioHardwareCreateProcessTap(description, &createdTapID)
        guard status == noErr, createdTapID != kAudioObjectUnknown else {
            throw CoreAudioError.osStatus(status, "AudioHardwareCreateProcessTap")
        }

        let resolvedUID = (try? CoreAudioHelpers.getTapUID(createdTapID)) ?? description.uuid.uuidString
        tapID = createdTapID
        tapUID = resolvedUID
        tappedProcessObjectID = processObjectID
        return (createdTapID, resolvedUID)
    }

    func destroyTap() {
        guard tapID != kAudioObjectUnknown else { return }
        _ = AudioHardwareDestroyProcessTap(tapID)
        tapID = kAudioObjectUnknown
        tapUID = nil
        tappedProcessObjectID = nil
    }
}
