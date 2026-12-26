import CoreAudio
import Foundation

struct VirtualReceiverDevice: Sendable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputChannels: Int
    let outputChannels: Int
}

@MainActor protocol ReceiverRecovery {
    func activate(physical: String, virtual: String) throws
    @discardableResult func restore() -> Bool
    func relinquish()
}

extension RouteRecoveryStore: ReceiverRecovery {}

protocol ReceiverListenerIO: AnyObject {
    @MainActor var monitoredDeviceID: AudioDeviceID { get }
    @MainActor func attach(to id: AudioDeviceID, deliver: @escaping @MainActor @Sendable (OutputControl) -> Void)
    @MainActor func removeAll()
}

@MainActor struct ReceiverDevices {
    let controls: any OutputControlIO
    let ids: () -> [AudioDeviceID]
    let name: (AudioDeviceID) throws -> String
    let channels: (AudioDeviceID, AudioObjectPropertyScope) -> Int
    let defaultID: () throws -> AudioDeviceID
    let output: (AudioDeviceID) throws -> OutputDeviceInfo
    let rate: (AudioDeviceID) throws -> Double
    let layout: (AudioDeviceID) throws -> Void
    let layoutMatches: @MainActor (AudioDeviceID) -> Bool

    static let system = ReceiverDevices(
        controls: HALOutputControlIO(), ids: CoreAudioHelpers.getAllDeviceIDs,
        name: CoreAudioHelpers.getDeviceName, channels: CoreAudioHelpers.getChannelCount,
        defaultID: CoreAudioHelpers.getDefaultOutputDeviceID, output: CoreAudioHelpers.getOutputDeviceInfo,
        rate: CoreAudioHelpers.getNominalSampleRate, layout: { id in
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelLayout,
                mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var writable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue else {
                throw CoreAudioError.invalidPropertyData("Virtual layout is not writable")
            }
            try CoreAudioHelpers.setAtmos714ChannelLayout(on: id)
        }, layoutMatches: hasAtmosLayout)

    // The setter only reports OSStatus. Confirm the explicit 12 labels and four unused outputs.
    private static func hasAtmosLayout(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelLayout,
            mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let expected: [AudioChannelLabel] = [
            kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
            kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround,
            kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight,
            kAudioChannelLabel_LeftTopFront, kAudioChannelLabel_RightTopFront,
            kAudioChannelLabel_LeftTopRear, kAudioChannelLabel_RightTopRear,
            kAudioChannelLabel_Unused, kAudioChannelLabel_Unused, kAudioChannelLabel_Unused, kAudioChannelLabel_Unused
        ]
        guard let header = MemoryLayout<AudioChannelLayout>.offset(of: \AudioChannelLayout.mChannelDescriptions) else { return false }
        let stride = MemoryLayout<AudioChannelDescription>.stride
        let bytes = header + expected.count * stride
        return withUnsafeTemporaryAllocation(byteCount: bytes, alignment: MemoryLayout<AudioChannelLayout>.alignment) { buffer in
            var size = UInt32(bytes)
            guard let base = buffer.baseAddress,
                  AudioObjectGetPropertyData(id, &address, 0, nil, &size, base) == noErr, size == bytes else { return false }
            let layout = base.load(as: AudioChannelLayout.self)
            return layout.mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelDescriptions &&
                layout.mNumberChannelDescriptions == expected.count && expected.indices.allSatisfy {
                    base.load(fromByteOffset: header + $0 * stride, as: AudioChannelDescription.self).mChannelLabel == expected[$0]
                }
        }
    }
}

/// Manages 12-channel `Atmos 7.1.4` virtual receiver routing via `BlackHole 16ch`:
/// - Automatically detects only the standard `BlackHole 16ch` UID and 16-in/16-out configuration.
/// - Programmatically writes the explicit 16-channel Apple `Atmos 7.1.4` layout so Apple Music / Infuse
///   output uncompressed discrete 5.1 / 7.1 / 7.1.4 PCM without touching Audio MIDI Setup.
/// - Works together with 16-channel Core Audio Process Tap (`TapTarget.multichannelDevice`), which intercepts
///   discrete audio pre-attenuation at full 0 dBFS via System Audio Recording permission only (no microphone input!).
/// - Mirrors macOS keyboard volume/mute changes on `BlackHole 16ch` onto the UID-verified physical DAC.
/// - Strictly restores macOS Default Output back to the real physical output on disengage/quit/sleep.
@MainActor
final class VirtualReceiverManager {
    static let preferredBlackHole16UID = "BlackHole16ch_UID"

    private nonisolated final class ListenerRegistry: @unchecked Sendable, ReceiverListenerIO {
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

        func attach(to virtualID: AudioDeviceID, deliver: @escaping @MainActor @Sendable (OutputControl) -> Void) {
            let block = VirtualReceiverManager.makeNonisolatedVolumeBlock(deliver)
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
            if !selectors.allSatisfy({ selector in added.contains { $0.0.mSelector == selector } }) {
                removeAll()
            }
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

    private let listenerRegistry: any ReceiverListenerIO
    private let recovery: any ReceiverRecovery
    private let devices: ReceiverDevices

    convenience init() {
        self.init(listeners: ListenerRegistry(), recovery: RouteRecoveryStore(), devices: .system)
    }

    init(listeners: any ReceiverListenerIO, recovery: any ReceiverRecovery, devices: ReceiverDevices) {
        listenerRegistry = listeners
        self.recovery = recovery
        self.devices = devices
    }

    private func controls(_ id: AudioDeviceID, _ uid: String) -> OutputControls {
        OutputControls(id: id, uid: uid, io: devices.controls)
    }

    private var mirror = VolumeMirror()
    private var seededLevel: Float?
    private var listenerGeneration: UInt64 = 0
    private var awaitingPhysicalCheck = true

    func beginPhysicalSession() {
        awaitingPhysicalCheck = true
        removeVolumeListeners()
        mirror = VolumeMirror()
        seededLevel = nil
    }

    func matchesRoute(_ physical: OutputControls) -> Bool {
        guard isPhysical(physical.id, physical.uid),
              let current = try? devices.defaultID() else { return false }
        if !isEngaged { return current == physical.id }
        guard let virtual = engagedVirtualDevice, current == virtual.id,
              isCurrentReceiver(virtual) else { return false }
        return savedPhysicalOutputUID == physical.uid && savedPhysicalOutputID == physical.id
    }

    /// While detached, reconcile changes already visible on the slider but not yet delivered by HAL.
    func finishPhysicalCheck(_ physical: OutputControls) -> Bool {
        guard matchesRoute(physical) else { return false }
        guard let virtual = engagedVirtualDevice else { return !isEngaged }
        removeVolumeListeners()
        let slider = controls(virtual.id, virtual.uid)
        let verified = reconcile(physical, slider) && matchesRoute(physical) && seed(physical, slider)
        guard matchesRoute(physical) else { return false }
        attachVolumeListeners(to: virtual.id)
        return verified && listenerRegistry.monitoredDeviceID == virtual.id
    }

    private func reconcile(_ physical: OutputControls, _ slider: OutputControls) -> Bool {
        guard let mute = slider.value(.mute), let level = slider.value(.volume) else { return false }
        if mute == 1 {
            guard matchesRoute(physical), physical.apply(.mute, 1, reductionsOnly: true) else { return false }
        }
        // An unseeded receiver can start at zero. Only a fall from an observed seed is a reduction.
        if let seededLevel, level < seededLevel {
            guard matchesRoute(physical), physical.protect(ceiling: min(level, 0.66), previous: [:]) != nil else { return false }
        }
        return true
    }

    private func seed(_ physical: OutputControls, _ slider: OutputControls) -> Bool {
        let hasMute = [UInt32(0), 1, 2].contains { physical.io.has(physical.id, .mute, $0) }
        let mute = physical.value(.mute)
        guard !hasMute || mute != nil, let level = physical.levels()?.values.min(),
              mirror.seed(from: physical, to: slider),
              let actual = slider.value(.volume), abs(actual - level) <= 0.02 else { return false }
        // A mute readback failure must not erase a confirmed volume baseline on retry.
        seededLevel = actual
        return slider.value(.mute) == (mute ?? 0) && (!hasMute || physical.value(.mute) == mute)
    }

    func enableVerifiedMirror() { awaitingPhysicalCheck = false }

    private(set) var isEngaged: Bool = false
    private(set) var savedPhysicalOutputUID: String?
    private(set) var savedPhysicalOutputID: AudioDeviceID = kAudioObjectUnknown
    private(set) var engagedVirtualDevice: VirtualReceiverDevice?

    /// Cheap point check for callers holding a receiver across a clock or graph transition.
    func isCurrentReceiver(_ receiver: VirtualReceiverDevice) -> Bool {
        receiver.id != kAudioObjectUnknown && receiver.uid == Self.preferredBlackHole16UID &&
            receiver.inputChannels == 16 && receiver.outputChannels == 16 &&
            devices.channels(receiver.id, kAudioObjectPropertyScopeInput) == 16 &&
            devices.channels(receiver.id, kAudioObjectPropertyScopeOutput) == 16 &&
            devices.controls.uid(receiver.id) == receiver.uid
    }

    func findVirtualReceiverDevice() -> VirtualReceiverDevice? {
        for id in devices.ids() where devices.controls.uid(id) == Self.preferredBlackHole16UID {
            guard let name = try? devices.name(id) else { continue }
            let candidate = VirtualReceiverDevice(id: id, uid: Self.preferredBlackHole16UID, name: name,
                                                  inputChannels: 16, outputChannels: 16)
            if isCurrentReceiver(candidate) { return candidate }
        }
        return nil
    }

    var isVirtualReceiverAvailable: Bool {
        findVirtualReceiverDevice() != nil
    }

    func isVirtualReceiverUID(_ uid: String) -> Bool {
        // Exclusion is broader than takeover: a lookalike must not be treated as a DAC.
        uid == Self.preferredBlackHole16UID || devices.ids().contains { id in
            devices.controls.uid(id) == uid && !isPhysical(id, uid)
        }
    }

    private func isPhysical(_ id: AudioDeviceID, _ uid: String) -> Bool {
        guard id != kAudioObjectUnknown, !uid.isEmpty, uid != Self.preferredBlackHole16UID,
              !uid.contains("AudioStage.aggregate"), let name = try? devices.name(id), !name.isEmpty,
              !name.localizedCaseInsensitiveContains("BlackHole"),
              devices.channels(id, kAudioObjectPropertyScopeOutput) > 0 else { return false }
        return devices.controls.uid(id) == uid
    }

    /// Resolves the true physical output device, even while `BlackHole 16ch` is currently set
    /// as macOS's default output device.
    func resolveRealPhysicalOutputDevice(preferredUIDs: Set<String> = []) -> OutputDeviceInfo? {
        if isEngaged {
            if let uid = savedPhysicalOutputUID,
               let id = devices.ids().first(where: { devices.controls.uid($0) == uid }),
               let info = try? devices.output(id), info.uid == uid, isPhysical(id, uid)
            {
                // A reconnected DAC may retain its UID, but never inherits the old listener's authority.
                if savedPhysicalOutputID != id { beginPhysicalSession() }
                savedPhysicalOutputID = id
                return info
            }
            if savedPhysicalOutputID != kAudioObjectUnknown,
               let info = try? devices.output(savedPhysicalOutputID),
               info.uid == savedPhysicalOutputUID, isPhysical(info.id, info.uid)
            {
                return info
            }
        }

        if let current = try? devices.output(devices.defaultID()),
           isPhysical(current.id, current.uid)
        {
            return current
        }

        // A manually selected virtual output is not permission to pick a physical sink.
        return nil
    }

    /// Checks whether the currently engaged physical output device is still connected and alive in Core Audio.
    func isEngagedPhysicalOutputStillPresent() -> Bool {
        guard isEngaged else { return false }
        guard let uid = savedPhysicalOutputUID else { return false }
        return isPhysical(savedPhysicalOutputID, uid) || devices.ids().contains {
            devices.controls.uid($0) == uid && isPhysical($0, uid)
        }
    }

    func recoverIfStuckOnVirtualDeviceAtLaunch() {
        if !isEngaged { recovery.restore() }
    }

    /// Retry a failed restore only for an existing journal, never an arbitrary fallback.
    func restorePhysicalOutputFromUnengagedVirtual() -> OutputDeviceInfo? {
        guard !isEngaged, recovery.restore(),
              let output = try? devices.output(devices.defaultID()),
              isPhysical(output.id, output.uid) else { return nil }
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
        let physical = controls(physicalOutput.id, physicalOutput.uid)
        guard matchesRoute(physical), isCurrentReceiver(virtualDevice) else {
            throw CoreAudioError.invalidPropertyData("Output identity changed")
        }
        try devices.layout(virtualDevice.id)

        // Clock writes belong to the serialized route transaction, never to graph startup.
        guard devices.layoutMatches(virtualDevice.id),
              AtmosClock.matches(try devices.rate(physicalOutput.id), sampleRate),
              AtmosClock.matches(try devices.rate(virtualDevice.id), sampleRate),
              matchesRoute(physical), isCurrentReceiver(virtualDevice) else {
            throw CoreAudioError.invalidPropertyData("Atmos layout, rate or endpoint changed during setup")
        }

        // Rebuilding the same route must not overwrite a pending slider change either.
        if !isEngaged {
            removeVolumeListeners()
            seededLevel = nil
            mirror = VolumeMirror()
            if canSeed {
                guard seed(physical, controls(virtualDevice.id, virtualDevice.uid)),
                      matchesRoute(physical), isCurrentReceiver(virtualDevice) else {
                    throw CoreAudioError.invalidPropertyData("Virtual volume not confirmed")
                }
            }
        }
    }

    /// Phase 2 (RIGHT AFTER `AudioDeviceStart` on the Aggregate Device):
    /// Attaches live volume/mute mirror listeners and switches macOS Default Output Device to `BlackHole 16ch`.
    func activateDefaultOutput(
        virtualDevice: VirtualReceiverDevice,
        physicalOutput: OutputDeviceInfo
    ) throws {
        guard matchesRoute(controls(physicalOutput.id, physicalOutput.uid)), isCurrentReceiver(virtualDevice),
              devices.layoutMatches(virtualDevice.id) else {
            throw CoreAudioError.invalidPropertyData("Output changed during startup")
        }
        do {
            try recovery.activate(physical: physicalOutput.uid, virtual: virtualDevice.uid)
            guard try devices.defaultID() == virtualDevice.id, isPhysical(physicalOutput.id, physicalOutput.uid),
                  isCurrentReceiver(virtualDevice) else {
                throw CoreAudioError.invalidPropertyData("Virtual output not confirmed")
            }
            attachVolumeListeners(to: virtualDevice.id)
            guard listenerRegistry.monitoredDeviceID == virtualDevice.id else {
                throw CoreAudioError.invalidPropertyData("Virtual controls not monitored")
            }
        } catch {
            removeVolumeListeners()
            recovery.restore()
            throw error
        }
        savedPhysicalOutputUID = physicalOutput.uid
        savedPhysicalOutputID = physicalOutput.id
        engagedVirtualDevice = virtualDevice
        isEngaged = true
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
        seededLevel = nil
        mirror = VolumeMirror()
        savedPhysicalOutputUID = nil
        savedPhysicalOutputID = kAudioObjectUnknown
        engagedVirtualDevice = nil
    }

    // MARK: - Live Volume & Mute Mirroring

    private func handleVirtualChange(_ control: OutputControl, deviceID: AudioDeviceID, generation: UInt64) {
        guard generation == listenerGeneration, isEngaged, let virtual = engagedVirtualDevice, virtual.id == deviceID,
              listenerRegistry.monitoredDeviceID == deviceID, let uid = savedPhysicalOutputUID else { return }
        let source = controls(deviceID, virtual.uid)
        let destination = controls(savedPhysicalOutputID, uid)
        guard matchesRoute(destination), control != .volume || seededLevel != nil else { return }
        mirror.changed(control, from: source, to: destination, protecting: awaitingPhysicalCheck)
    }

    private func attachVolumeListeners(to virtualID: AudioDeviceID) {
        listenerRegistry.attach(to: virtualID) { [weak self, generation = listenerGeneration] control in
            self?.handleVirtualChange(control, deviceID: virtualID, generation: generation)
        }
    }

    private func removeVolumeListeners() {
        listenerGeneration &+= 1
        listenerRegistry.removeAll()
    }

    private nonisolated static func makeNonisolatedVolumeBlock(
        _ deliver: @escaping @MainActor @Sendable (OutputControl) -> Void
    ) -> AudioObjectPropertyListenerBlock {
        { count, addresses in
            let changed = UnsafeBufferPointer(start: addresses, count: Int(count))
            for control in OutputControl.allCases where changed.contains(where: { $0.mSelector == control.selector }) {
                Task { @MainActor in
                    deliver(control)
                }
            }
        }
    }

}
