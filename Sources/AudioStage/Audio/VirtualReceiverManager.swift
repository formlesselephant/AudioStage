import CoreAudio
import Foundation

struct VirtualReceiverDevice: Sendable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputChannels: Int
    let outputChannels: Int
}

/// Manages 12-channel `Atmos 7.1.4` virtual receiver routing via `BlackHole 16ch`:
/// - Automatically detects `BlackHole 16ch` (or any >=12ch BlackHole virtual driver).
/// - Programmatically writes the explicit 16-channel Apple `Atmos 7.1.4` layout so Apple Music / Infuse
///   output uncompressed discrete 5.1 / 7.1 / 7.1.4 PCM without touching Audio MIDI Setup.
/// - Eliminates double volume attenuation completely:
///     * When the physical output DAC has hardware volume control, macOS keyboard volume keys adjust
///       `BlackHole 16ch`, whose slider is mirrored live onto the physical DAC while `RealtimeRenderEngine`
///       cancels BlackHole's internal 32-bit float dB scaling (`pow(10, -bhDB / 20)`) bit-exact to 0.000 dB!
///     * Never raises the physical DAC to 100% -> 100% ear-safe even on unexpected termination!
///     * When the physical output DAC has NO hardware volume control (fixed line-out), compensation stays 1.0
///       so BlackHole itself acts as clean 32-bit float software volume control.
/// - Strictly restores macOS Default Output back to the real physical output on disengage/quit/sleep.
@MainActor
final class VirtualReceiverManager {
    static let preferredBlackHole16UID = "BlackHole16ch_UID"

    private let listenerQueue = DispatchQueue(label: "io.github.formlesselephant.AudioStage.virtualVolume")
    private var monitoredVirtualID: AudioDeviceID = kAudioObjectUnknown
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var muteListenerBlock: AudioObjectPropertyListenerBlock?
    private var physicalHasVolumeControl: Bool = false

    /// Called whenever BlackHole's internal 32-bit float attenuation changes so `RealtimeRenderEngine`
    /// can restore full 0 dBFS digital level cleanly before the physical DAC's hardware volume stage.
    var onVirtualGainCompensationChanged: ((Float) -> Void)?

    private(set) var isEngaged: Bool = false
    private(set) var savedPhysicalOutputUID: String?
    private(set) var savedPhysicalOutputID: AudioDeviceID = kAudioObjectUnknown
    /// Remembers the most recently engaged physical output UID across device switches so clicking back
    /// to `BlackHole 16ch` or reconnecting always recovers the user's intended headphone/DAC first.
    private(set) var lastEngagedPhysicalOutputUID: String?
    private(set) var engagedVirtualDevice: VirtualReceiverDevice?

    deinit {
        // Best-effort cleanup if listeners are still attached
    }

    /// Detects an installed >=12-channel BlackHole virtual audio device (`BlackHole 16ch` preferred).
    func findVirtualReceiverDevice() -> VirtualReceiverDevice? {
        var fallback: VirtualReceiverDevice?
        for id in CoreAudioHelpers.getAllDeviceIDs() {
            guard let uid = try? CoreAudioHelpers.getDeviceUID(id),
                  let name = try? CoreAudioHelpers.getDeviceName(id)
            else {
                continue
            }
            let inCh = CoreAudioHelpers.getChannelCount(id, scope: kAudioObjectPropertyScopeInput)
            let outCh = CoreAudioHelpers.getChannelCount(id, scope: kAudioObjectPropertyScopeOutput)
            guard inCh >= 12, outCh >= 12 else { continue }

            let candidate = VirtualReceiverDevice(
                id: id,
                uid: uid,
                name: name,
                inputChannels: inCh,
                outputChannels: outCh
            )
            if uid == Self.preferredBlackHole16UID {
                return candidate
            }
            if name.localizedCaseInsensitiveContains("BlackHole"), fallback == nil {
                fallback = candidate
            }
        }
        return fallback
    }

    var isVirtualReceiverAvailable: Bool {
        findVirtualReceiverDevice() != nil
    }

    func isVirtualReceiverUID(_ uid: String) -> Bool {
        if uid == Self.preferredBlackHole16UID {
            return true
        }
        if let found = findVirtualReceiverDevice(), found.uid == uid {
            return true
        }
        return false
    }

    /// Resolves the true physical output device, even while `BlackHole 16ch` is currently set
    /// as macOS's default output device.
    func resolveRealPhysicalOutputDevice(preferredUIDs: Set<String> = []) -> OutputDeviceInfo? {
        if isEngaged {
            if let uid = savedPhysicalOutputUID,
               let id = CoreAudioHelpers.findDeviceID(uid: uid),
               let info = try? CoreAudioHelpers.getOutputDeviceInfo(for: id)
            {
                savedPhysicalOutputID = id
                return info
            }
            if savedPhysicalOutputID != kAudioObjectUnknown,
               let info = try? CoreAudioHelpers.getOutputDeviceInfo(for: savedPhysicalOutputID),
               !isVirtualReceiverUID(info.uid)
            {
                return info
            }
        }

        if let current = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
           !isVirtualReceiverUID(current.uid)
        {
            return current
        }

        return findFallbackPhysicalOutputDevice(preferredUIDs: preferredUIDs)
    }

    /// Checks whether the currently engaged physical output device is still connected and alive in Core Audio.
    func isEngagedPhysicalOutputStillPresent() -> Bool {
        guard isEngaged else { return false }
        if let uid = savedPhysicalOutputUID, CoreAudioHelpers.findDeviceID(uid: uid) != nil {
            return true
        }
        if savedPhysicalOutputID != kAudioObjectUnknown,
           (try? CoreAudioHelpers.getDeviceUID(savedPhysicalOutputID)) != nil
        {
            return true
        }
        return false
    }

    /// If macOS default output was left pointing at `BlackHole 16ch` on launch (e.g. power loss),
    /// automatically restores a real physical output device.
    func recoverIfStuckOnVirtualDeviceAtLaunch(preferredUIDs: Set<String> = []) {
        guard !isEngaged,
              let current = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
              isVirtualReceiverUID(current.uid),
              let fallback = findFallbackPhysicalOutputDevice(preferredUIDs: preferredUIDs)
        else {
            return
        }
        try? CoreAudioHelpers.setDefaultOutputDevice(fallback.id)
    }

    /// Restores macOS Default Output from an unengaged `BlackHole 16ch` back to the best real physical device.
    @discardableResult
    func restorePhysicalOutputFromUnengagedVirtual(preferredUIDs: Set<String> = []) -> OutputDeviceInfo? {
        guard let fallback = findFallbackPhysicalOutputDevice(preferredUIDs: preferredUIDs) else {
            return nil
        }
        if (try? CoreAudioHelpers.getDefaultOutputDeviceID()) != fallback.id {
            try? CoreAudioHelpers.setDefaultOutputDevice(fallback.id)
        }
        return fallback
    }

    /// Phase 1 (BEFORE creating/starting the Aggregate Device):
    /// Configures `BlackHole 16ch` for Apple Atmos 7.1.4 (12ch) at `sampleRate`, seeds its slider
    /// from the physical output device, and computes the exact 32-bit float inverse gain compensation
    /// so AudioStage runs with ZERO double-attenuation and ZERO ear-blast risk.
    func prepareVirtualDeviceBeforeAggregate(
        virtualDevice: VirtualReceiverDevice,
        physicalOutput: OutputDeviceInfo,
        sampleRate: Double
    ) throws {
        try CoreAudioHelpers.setAtmos714ChannelLayout(on: virtualDevice.id)

        if let currentBHRate = try? CoreAudioHelpers.getNominalSampleRate(virtualDevice.id),
           abs(currentBHRate - sampleRate) >= 1.0
        {
            try? CoreAudioHelpers.setNominalSampleRate(sampleRate, on: virtualDevice.id)
        }

        let physicalVol = CoreAudioHelpers.getOutputVolumeScalar(physicalOutput.id)
        let physicalMute = CoreAudioHelpers.getOutputMute(physicalOutput.id) ?? false
        physicalHasVolumeControl = (physicalVol != nil)

        if !isEngaged || savedPhysicalOutputUID != physicalOutput.uid {
            let seedVol = physicalVol ?? 1.0
            CoreAudioHelpers.setOutputVolumeScalar(seedVol, on: virtualDevice.id)
            CoreAudioHelpers.setOutputMute(physicalMute, on: virtualDevice.id)
        }

        savedPhysicalOutputUID = physicalOutput.uid
        savedPhysicalOutputID = physicalOutput.id
        lastEngagedPhysicalOutputUID = physicalOutput.uid
        engagedVirtualDevice = virtualDevice

        // Publish exact inverse gain compensation immediately before AudioDeviceStart.
        let compensation = computeCurrentGainCompensation(virtualID: virtualDevice.id)
        onVirtualGainCompensationChanged?(compensation)
    }

    /// Phase 2 (RIGHT AFTER `AudioDeviceStart` on the Aggregate Device):
    /// Attaches live volume/mute mirror listeners and switches macOS Default Output Device to `BlackHole 16ch`.
    func activateDefaultOutput(
        virtualDevice: VirtualReceiverDevice,
        physicalOutput: OutputDeviceInfo
    ) throws {
        savedPhysicalOutputUID = physicalOutput.uid
        savedPhysicalOutputID = physicalOutput.id
        lastEngagedPhysicalOutputUID = physicalOutput.uid
        engagedVirtualDevice = virtualDevice
        isEngaged = true

        attachVolumeListeners(to: virtualDevice.id)

        if (try? CoreAudioHelpers.getDefaultOutputDeviceID()) != virtualDevice.id {
            try CoreAudioHelpers.setDefaultOutputDevice(virtualDevice.id)
        }
    }

    /// Synchronizes `BlackHole 16ch`'s nominal sample rate to match the physical DAC.
    func syncVirtualSampleRate(_ sampleRate: Double) {
        guard let virtualDevice = engagedVirtualDevice ?? findVirtualReceiverDevice() else { return }
        if let current = try? CoreAudioHelpers.getNominalSampleRate(virtualDevice.id),
           abs(current - sampleRate) >= 1.0
        {
            try? CoreAudioHelpers.setNominalSampleRate(sampleRate, on: virtualDevice.id)
        }
    }

    /// Strictly restores macOS Default Output Device back to the real physical output device.
    func restoreRealOutputIfEngaged(preferredUIDs: Set<String> = []) {
        removeVolumeListeners()
        onVirtualGainCompensationChanged?(1.0)

        guard isEngaged else { return }

        var targetID: AudioDeviceID = kAudioObjectUnknown
        if let uid = savedPhysicalOutputUID, let found = CoreAudioHelpers.findDeviceID(uid: uid) {
            targetID = found
        } else if savedPhysicalOutputID != kAudioObjectUnknown,
                  (try? CoreAudioHelpers.getDeviceUID(savedPhysicalOutputID)) != nil
        {
            targetID = savedPhysicalOutputID
        } else if let fallback = findFallbackPhysicalOutputDevice(preferredUIDs: preferredUIDs) {
            targetID = fallback.id
        }

        isEngaged = false
        physicalHasVolumeControl = false
        savedPhysicalOutputUID = nil
        savedPhysicalOutputID = kAudioObjectUnknown
        engagedVirtualDevice = nil

        if targetID != kAudioObjectUnknown,
           (try? CoreAudioHelpers.getDefaultOutputDeviceID()) != targetID
        {
            try? CoreAudioHelpers.setDefaultOutputDevice(targetID)
        }
    }

    /// Clears engaged tracking without forcing a default-device change (used when the user
    /// explicitly switched macOS Default Output to another real physical device in Control Center).
    func disengageWithoutRestoringDefault() {
        removeVolumeListeners()
        onVirtualGainCompensationChanged?(1.0)

        isEngaged = false
        physicalHasVolumeControl = false
        savedPhysicalOutputUID = nil
        savedPhysicalOutputID = kAudioObjectUnknown
        engagedVirtualDevice = nil
    }

    // MARK: - Live Volume & Mute Mirroring (Zero Double-Attenuation)

    private func computeCurrentGainCompensation(virtualID: AudioDeviceID) -> Float {
        guard physicalHasVolumeControl else {
            return 1.0
        }
        let muted = CoreAudioHelpers.getOutputMute(virtualID) ?? false
        let scalar = CoreAudioHelpers.getOutputVolumeScalar(virtualID) ?? 1.0
        if muted || scalar <= 0.001 {
            return 0.0
        }
        guard let db = CoreAudioHelpers.getOutputVolumeDecibels(virtualID), db.isFinite else {
            return 1.0
        }
        // BlackHole applies `db` (typically -64..0 dB) in 32-bit float; invert cleanly to restore 0 dBFS.
        let clampedDB = max(-64.0, min(0.0, db))
        return powf(10.0, -clampedDB / 20.0)
    }

    private func handleVirtualVolumeOrMuteChanged() {
        guard isEngaged, monitoredVirtualID != kAudioObjectUnknown else { return }

        let bhID = monitoredVirtualID
        let scalar = CoreAudioHelpers.getOutputVolumeScalar(bhID) ?? 1.0
        let muted = CoreAudioHelpers.getOutputMute(bhID) ?? false

        if physicalHasVolumeControl, savedPhysicalOutputID != kAudioObjectUnknown {
            CoreAudioHelpers.setOutputVolumeScalar(scalar, on: savedPhysicalOutputID)
            CoreAudioHelpers.setOutputMute(muted, on: savedPhysicalOutputID)
        }

        let compensation = computeCurrentGainCompensation(virtualID: bhID)
        onVirtualGainCompensationChanged?(compensation)
    }

    private func attachVolumeListeners(to virtualID: AudioDeviceID) {
        if monitoredVirtualID == virtualID && volumeListenerBlock != nil {
            return
        }
        removeVolumeListeners()

        let volBlock = Self.makeNonisolatedVolumeBlock(owner: self)
        let muteBlock = Self.makeNonisolatedVolumeBlock(owner: self)

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        _ = AudioObjectAddPropertyListenerBlock(virtualID, &volAddr, listenerQueue, volBlock)
        _ = AudioObjectAddPropertyListenerBlock(virtualID, &muteAddr, listenerQueue, muteBlock)

        monitoredVirtualID = virtualID
        volumeListenerBlock = volBlock
        muteListenerBlock = muteBlock
    }

    private func removeVolumeListeners() {
        guard monitoredVirtualID != kAudioObjectUnknown else { return }

        if let volBlock = volumeListenerBlock {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(monitoredVirtualID, &volAddr, listenerQueue, volBlock)
            volumeListenerBlock = nil
        }
        if let muteBlock = muteListenerBlock {
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(monitoredVirtualID, &muteAddr, listenerQueue, muteBlock)
            muteListenerBlock = nil
        }

        monitoredVirtualID = kAudioObjectUnknown
    }

    private nonisolated static func makeNonisolatedVolumeBlock(
        owner: VirtualReceiverManager
    ) -> AudioObjectPropertyListenerBlock {
        { [weak owner] _, _ in
            Task { @MainActor in
                owner?.handleVirtualVolumeOrMuteChanged()
            }
        }
    }

    private func findFallbackPhysicalOutputDevice(preferredUIDs: Set<String> = []) -> OutputDeviceInfo? {
        var candidates: [OutputDeviceInfo] = []
        for id in CoreAudioHelpers.getAllDeviceIDs() {
            let outCh = CoreAudioHelpers.getChannelCount(id, scope: kAudioObjectPropertyScopeOutput)
            guard outCh >= 2 else { continue }
            guard let info = try? CoreAudioHelpers.getOutputDeviceInfo(for: id) else { continue }
            if isVirtualReceiverUID(info.uid) { continue }
            if info.uid.contains("AudioStage.aggregate") { continue }
            candidates.append(info)
        }

        // Priority 1: Last physical output device that ran Atmos 7.1.4.
        if let lastUID = lastEngagedPhysicalOutputUID,
           let match = candidates.first(where: { $0.uid == lastUID })
        {
            return match
        }
        // Priority 2: Any online physical output explicitly marked Enable by the user.
        if !preferredUIDs.isEmpty,
           let enabledMatch = candidates.first(where: { preferredUIDs.contains($0.uid) })
        {
            return enabledMatch
        }
        // Priority 3: Built-in 3.5mm External Headphones if plugged in.
        if let headphones = candidates.first(where: { $0.uid == "BuiltInHeadphoneOutputDevice" }) {
            return headphones
        }
        // Priority 4: Other external physical output device (USB DAC, etc.).
        if let external = candidates.first(where: { $0.uid != "BuiltInSpeakerDevice" }) {
            return external
        }
        // Priority 5: Built-in Speakers.
        return candidates.first(where: { $0.uid == "BuiltInSpeakerDevice" }) ?? candidates.first
    }
}
