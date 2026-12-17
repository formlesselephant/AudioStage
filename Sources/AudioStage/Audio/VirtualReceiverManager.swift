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
/// - Works together with 16-channel Core Audio Process Tap (`TapTarget.multichannelDevice`), which intercepts
///   discrete audio pre-attenuation at full 0 dBFS via System Audio Recording permission only (no microphone input!).
/// - Mirrors macOS keyboard volume/mute changes on `BlackHole 16ch` live onto the physical DAC (100% ear-safe).
/// - Strictly restores macOS Default Output back to the real physical output on disengage/quit/sleep.
@MainActor
final class VirtualReceiverManager {
    static let preferredBlackHole16UID = "BlackHole16ch_UID"

    private final class ListenerRegistry: @unchecked Sendable {
        let queue = DispatchQueue(label: "io.github.formlesselephant.AudioStage.virtualVolume")
        private let lock = NSLock()
        private var deviceID: AudioDeviceID = kAudioObjectUnknown
        private var registrations: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

        deinit {
            removeAll()
        }

        var monitoredDeviceID: AudioDeviceID {
            lock.lock()
            defer { lock.unlock() }
            return deviceID
        }

        func attach(to virtualID: AudioDeviceID, block: @escaping AudioObjectPropertyListenerBlock) {
            lock.lock()
            if deviceID == virtualID && !registrations.isEmpty {
                lock.unlock()
                return
            }
            lock.unlock()

            removeAll()

            let elements: [AudioObjectPropertyElement] = [kAudioObjectPropertyElementMain, 1, 2]
            let selectors: [AudioObjectPropertySelector] = [
                kAudioDevicePropertyVolumeScalar,
                kAudioDevicePropertyMute
            ]
            var added: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
            for selector in selectors {
                for element in elements {
                    var addr = AudioObjectPropertyAddress(
                        mSelector: selector,
                        mScope: kAudioObjectPropertyScopeOutput,
                        mElement: element
                    )
                    if AudioObjectHasProperty(virtualID, &addr) {
                        let status = AudioObjectAddPropertyListenerBlock(virtualID, &addr, queue, block)
                        if status == noErr {
                            added.append((addr, block))
                        }
                    }
                }
            }

            lock.lock()
            deviceID = virtualID
            registrations = added
            lock.unlock()
        }

        func removeAll() {
            lock.lock()
            let currentID = deviceID
            let currentRegs = registrations
            deviceID = kAudioObjectUnknown
            registrations.removeAll()
            lock.unlock()

            guard currentID != kAudioObjectUnknown else { return }
            for (addr, block) in currentRegs {
                var mutableAddr = addr
                _ = AudioObjectRemovePropertyListenerBlock(currentID, &mutableAddr, queue, block)
            }
        }
    }

    private let listenerRegistry = ListenerRegistry()
    private var physicalHasVolumeControl: Bool = false

    private(set) var isEngaged: Bool = false
    private(set) var savedPhysicalOutputUID: String?
    private(set) var savedPhysicalOutputID: AudioDeviceID = kAudioObjectUnknown
    /// Remembers the most recently engaged physical output UID across device switches so clicking back
    /// to `BlackHole 16ch` or reconnecting always recovers the user's intended headphone/DAC first.
    private(set) var lastEngagedPhysicalOutputUID: String?
    private(set) var engagedVirtualDevice: VirtualReceiverDevice?

    deinit {
        listenerRegistry.removeAll()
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
            let seedVol = physicalVol ?? PreferencesStore.safeNewDeviceVolumeScalar
            CoreAudioHelpers.setOutputVolumeScalar(seedVol, on: virtualDevice.id)
            CoreAudioHelpers.setOutputMute(physicalMute, on: virtualDevice.id)
        }

        savedPhysicalOutputUID = physicalOutput.uid
        savedPhysicalOutputID = physicalOutput.id
        lastEngagedPhysicalOutputUID = physicalOutput.uid
        engagedVirtualDevice = virtualDevice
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

        isEngaged = false
        physicalHasVolumeControl = false
        savedPhysicalOutputUID = nil
        savedPhysicalOutputID = kAudioObjectUnknown
        engagedVirtualDevice = nil
    }

    // MARK: - Live Volume & Mute Mirroring

    private func handleVirtualVolumeOrMuteChanged() {
        let bhID = listenerRegistry.monitoredDeviceID
        guard isEngaged, bhID != kAudioObjectUnknown else { return }

        let scalar = CoreAudioHelpers.getOutputVolumeScalar(bhID) ?? PreferencesStore.safeNewDeviceVolumeScalar
        let muted = CoreAudioHelpers.getOutputMute(bhID) ?? false

        // Re-resolve physical AudioDeviceID via UID if Core Audio reassigned it after reconnect.
        var targetPhysicalID = savedPhysicalOutputID
        if targetPhysicalID == kAudioObjectUnknown || (try? CoreAudioHelpers.getDeviceUID(targetPhysicalID)) == nil {
            if let uid = savedPhysicalOutputUID, let resolved = CoreAudioHelpers.findDeviceID(uid: uid) {
                savedPhysicalOutputID = resolved
                targetPhysicalID = resolved
                physicalHasVolumeControl = (CoreAudioHelpers.getOutputVolumeScalar(resolved) != nil)
            } else {
                targetPhysicalID = kAudioObjectUnknown
            }
        }

        if physicalHasVolumeControl, targetPhysicalID != kAudioObjectUnknown {
            CoreAudioHelpers.setOutputVolumeScalar(scalar, on: targetPhysicalID)
            CoreAudioHelpers.setOutputMute(muted, on: targetPhysicalID)
        }
    }

    private func attachVolumeListeners(to virtualID: AudioDeviceID) {
        let block = Self.makeNonisolatedVolumeBlock(owner: self)
        listenerRegistry.attach(to: virtualID, block: block)
    }

    private func removeVolumeListeners() {
        listenerRegistry.removeAll()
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
