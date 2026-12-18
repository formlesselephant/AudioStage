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
/// - Mirrors macOS keyboard volume/mute changes on `BlackHole 16ch` onto the UID-verified physical DAC.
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
    private let recovery = RouteRecoveryStore()
    private var mirror = VolumeMirror()
    private var listenerGeneration: UInt64 = 0
    private var awaitingPhysicalCheck = true

    func beginPhysicalSession() {
        awaitingPhysicalCheck = true
        removeVolumeListeners()
        mirror = VolumeMirror()
    }

    func matchesRoute(_ physical: OutputControls) -> Bool {
        guard (try? CoreAudioHelpers.getDeviceUID(physical.id)) == physical.uid,
              let current = try? CoreAudioHelpers.getDefaultOutputDeviceID() else { return false }
        if !isEngaged { return current == physical.id }
        guard let virtual = engagedVirtualDevice, current == virtual.id,
              (try? CoreAudioHelpers.getDeviceUID(current)) == virtual.uid else { return false }
        return savedPhysicalOutputUID == physical.uid && savedPhysicalOutputID == physical.id
    }

    /// Re-seed from the verified physical endpoint, not a previous virtual slider.
    func finishPhysicalCheck(_ physical: OutputControls) -> Bool {
        if isEngaged {
            guard let virtual = engagedVirtualDevice, savedPhysicalOutputUID == physical.uid,
                  savedPhysicalOutputID == physical.id,
                  (try? CoreAudioHelpers.getDefaultOutputDeviceID()) == virtual.id else { return false }
            removeVolumeListeners()
            let seeded = mirror.seed(from: physical, to: OutputControls(id: virtual.id, uid: virtual.uid))
            attachVolumeListeners(to: virtual.id)
            guard seeded else { return false }
        }
        return true
    }

    func enableVerifiedMirror() { awaitingPhysicalCheck = false }

    private(set) var isEngaged: Bool = false
    private(set) var savedPhysicalOutputUID: String?
    private(set) var savedPhysicalOutputID: AudioDeviceID = kAudioObjectUnknown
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
               let info = try? CoreAudioHelpers.getOutputDeviceInfo(for: id), info.uid == uid
            {
                savedPhysicalOutputID = id
                return info
            }
            if savedPhysicalOutputID != kAudioObjectUnknown,
               let info = try? CoreAudioHelpers.getOutputDeviceInfo(for: savedPhysicalOutputID),
               info.uid == savedPhysicalOutputUID, !isVirtualReceiverUID(info.uid)
            {
                return info
            }
        }

        if let current = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
           !isVirtualReceiverUID(current.uid)
        {
            return current
        }

        // A manually selected virtual output is not permission to pick a physical sink.
        return nil
    }

    /// Checks whether the currently engaged physical output device is still connected and alive in Core Audio.
    func isEngagedPhysicalOutputStillPresent() -> Bool {
        guard isEngaged else { return false }
        if let uid = savedPhysicalOutputUID, CoreAudioHelpers.findDeviceID(uid: uid) != nil {
            return true
        }
        if savedPhysicalOutputID != kAudioObjectUnknown, let uid = savedPhysicalOutputUID,
           (try? CoreAudioHelpers.getDeviceUID(savedPhysicalOutputID)) == uid
        {
            return true
        }
        return false
    }

    func recoverIfStuckOnVirtualDeviceAtLaunch() {
        if !isEngaged { recovery.restore() }
    }

    /// Retry a failed restore only for an existing journal, never an arbitrary fallback.
    func restorePhysicalOutputFromUnengagedVirtual() -> OutputDeviceInfo? {
        guard !isEngaged, recovery.restore(),
              let output = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
              !isVirtualReceiverUID(output.uid) else { return nil }
        return output
    }

    /// Phase 1 (BEFORE creating/starting the Aggregate Device):
    /// Configures `BlackHole 16ch` for Apple Atmos 7.1.4 (12ch) at `sampleRate`, seeds its slider
    /// from the physical device without adding a second gain stage.
    func prepareVirtualDeviceBeforeAggregate(
        canSeed: Bool,
        virtualDevice: VirtualReceiverDevice,
        physicalOutput: OutputDeviceInfo,
        sampleRate: Double
    ) throws {
        guard try CoreAudioHelpers.getDeviceUID(virtualDevice.id) == virtualDevice.uid,
              try CoreAudioHelpers.getDeviceUID(physicalOutput.id) == physicalOutput.uid else {
            throw CoreAudioError.invalidPropertyData("Output identity changed")
        }
        try CoreAudioHelpers.setAtmos714ChannelLayout(on: virtualDevice.id)

        if let currentBHRate = try? CoreAudioHelpers.getNominalSampleRate(virtualDevice.id),
           abs(currentBHRate - sampleRate) >= 1.0
        {
            try? CoreAudioHelpers.setNominalSampleRate(sampleRate, on: virtualDevice.id)
        }

        if awaitingPhysicalCheck || !isEngaged || savedPhysicalOutputUID != physicalOutput.uid || engagedVirtualDevice?.id != virtualDevice.id {
            removeVolumeListeners()
            if canSeed {
                mirror.seed(from: OutputControls(id: physicalOutput.id, uid: physicalOutput.uid),
                            to: OutputControls(id: virtualDevice.id, uid: virtualDevice.uid))
            }
        }

    }

    /// Phase 2 (RIGHT AFTER `AudioDeviceStart` on the Aggregate Device):
    /// Attaches live volume/mute mirror listeners and switches macOS Default Output Device to `BlackHole 16ch`.
    func activateDefaultOutput(
        virtualDevice: VirtualReceiverDevice,
        physicalOutput: OutputDeviceInfo
    ) throws {
        guard try CoreAudioHelpers.getDeviceUID(virtualDevice.id) == virtualDevice.uid,
              try CoreAudioHelpers.getDeviceUID(physicalOutput.id) == physicalOutput.uid else {
            throw CoreAudioError.invalidPropertyData("Output changed during startup")
        }
        do {
            try recovery.activate(physical: physicalOutput.uid, virtual: virtualDevice.uid)
        } catch {
            recovery.restore()
            throw error
        }
        savedPhysicalOutputUID = physicalOutput.uid
        savedPhysicalOutputID = physicalOutput.id
        engagedVirtualDevice = virtualDevice
        isEngaged = true
        attachVolumeListeners(to: virtualDevice.id)
    }

    /// Synchronizes `BlackHole 16ch`'s nominal sample rate to match the physical DAC.
    func syncVirtualSampleRate(_ sampleRate: Double) {
        guard let virtualDevice = engagedVirtualDevice,
              (try? CoreAudioHelpers.getDeviceUID(virtualDevice.id)) == virtualDevice.uid else { return }
        if let current = try? CoreAudioHelpers.getNominalSampleRate(virtualDevice.id),
           abs(current - sampleRate) >= 1.0
        {
            try? CoreAudioHelpers.setNominalSampleRate(sampleRate, on: virtualDevice.id)
        }
    }

    /// Strictly restores macOS Default Output Device back to the real physical output device.
    func restoreRealOutputIfEngaged() {
        guard isEngaged else { return }
        removeVolumeListeners()
        recovery.restore()
        clearEngagement()
    }

    /// Clears engaged tracking without forcing a default-device change (used when the user
    /// explicitly switched macOS Default Output to another real physical device in Control Center).
    func disengageWithoutRestoringDefault() {
        removeVolumeListeners()
        recovery.relinquish()
        clearEngagement()
    }

    private func clearEngagement() {
        isEngaged = false
        savedPhysicalOutputUID = nil
        savedPhysicalOutputID = kAudioObjectUnknown
        engagedVirtualDevice = nil
    }

    // MARK: - Live Volume & Mute Mirroring

    private func handleVirtualChange(_ control: OutputControl, deviceID: AudioDeviceID, generation: UInt64) {
        guard generation == listenerGeneration, isEngaged, let virtual = engagedVirtualDevice, virtual.id == deviceID,
              listenerRegistry.monitoredDeviceID == deviceID, let uid = savedPhysicalOutputUID else { return }
        guard (try? CoreAudioHelpers.getDefaultOutputDeviceID()) == deviceID,
              (try? CoreAudioHelpers.getDeviceUID(savedPhysicalOutputID)) == uid else { return }
        let source = OutputControls(id: deviceID, uid: virtual.uid)
        let destination = OutputControls(id: savedPhysicalOutputID, uid: uid)
        mirror.changed(control, from: source, to: destination, protecting: awaitingPhysicalCheck)
    }

    private func attachVolumeListeners(to virtualID: AudioDeviceID) {
        let block = Self.makeNonisolatedVolumeBlock(owner: self, deviceID: virtualID, generation: listenerGeneration)
        listenerRegistry.attach(to: virtualID, block: block)
    }

    private func removeVolumeListeners() {
        listenerGeneration &+= 1
        listenerRegistry.removeAll()
    }

    private nonisolated static func makeNonisolatedVolumeBlock(
        owner: VirtualReceiverManager, deviceID: AudioDeviceID, generation: UInt64
    ) -> AudioObjectPropertyListenerBlock {
        { [weak owner] count, addresses in
            let changed = UnsafeBufferPointer(start: addresses, count: Int(count))
            for control in OutputControl.allCases where changed.contains(where: { $0.mSelector == control.selector }) {
                Task { @MainActor in
                    owner?.handleVirtualChange(control, deviceID: deviceID, generation: generation)
                }
            }
        }
    }

}
