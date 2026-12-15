import CoreAudio
import Foundation

enum TapTarget: Sendable, Equatable {
    case allSystem(excludedProcessIDs: [AudioObjectID])
    case selectedProcesses(includedProcessIDs: [AudioObjectID])
}

@MainActor
final class ProcessTapManager {
    private(set) var tapID: AudioObjectID = kAudioObjectUnknown
    private(set) var tapUID: String?
    private(set) var currentTarget: TapTarget?

    /// Returns the existing live tap if it is already muting and tapping the exact same target.
    func reusableTap(for target: TapTarget) -> (tapID: AudioObjectID, tapUID: String)? {
        guard tapID != kAudioObjectUnknown,
              let uid = tapUID,
              currentTarget == target
        else {
            return nil
        }
        return (tapID, uid)
    }

    func createTap(for target: TapTarget) throws -> (tapID: AudioObjectID, tapUID: String) {
        destroyTap()

        let description: CATapDescription
        switch target {
        case .allSystem(let excludedProcessIDs):
            var safeExcluded = Set(excludedProcessIDs)
            if let selfObj = CoreAudioHelpers.getProcessObjectID(forPID: ProcessInfo.processInfo.processIdentifier) {
                safeExcluded.insert(selfObj)
            }
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: safeExcluded.sorted())
        case .selectedProcesses(let includedProcessIDs):
            description = CATapDescription(stereoMixdownOfProcesses: includedProcessIDs)
        }

        description.name = "AudioStage Tap"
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
        currentTarget = target
        return (createdTapID, resolvedUID)
    }

    func destroyTap() {
        guard tapID != kAudioObjectUnknown else { return }
        _ = AudioHardwareDestroyProcessTap(tapID)
        tapID = kAudioObjectUnknown
        tapUID = nil
        currentTarget = nil
    }
}
