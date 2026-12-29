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
    var retiredWithoutRestoring: Bool { get }
    func activate(physical: String, virtual: String) throws
    func restoreOutcome(referenceLevel: Float?, observedPhysicalUID: String?) -> (RouteRecoveryStore.RestoreOutcome, acceptedUID: String?)
    func relinquishOutcome() -> RouteRecoveryStore.RestoreOutcome
}

extension ReceiverRecovery {
    var retiredWithoutRestoring: Bool { false }
}

/// The journal owns retry policy. Check the live endpoints at the write boundary, including
/// for records from earlier launches whose physical/virtual fields were never validated here.
@MainActor final class ReceiverJournal: ReceiverRecovery {
    private final class CheckedOutput: DefaultOutputAccess {
        let base: any DefaultOutputAccess
        let devices: ReceiverDevices
        var referenceLevel: Float?
        var claiming = false
        var acceptedUID: String?

        init(base: any DefaultOutputAccess, devices: ReceiverDevices) {
            self.base = base
            self.devices = devices
        }

        func current() throws -> String { try base.current() }

        func change(from: String, to: String) throws {
            let virtual = claiming ? to : from
            let physical = claiming ? from : to
            guard let receiver = devices.uniqueID(virtual), devices.isReceiver(receiver, virtual) else {
                throw OutputChangeError.sourceChanged
            }
            guard let dac = devices.uniqueID(physical), devices.isPhysical(dac, physical),
                  devices.hasPhysicalTransport(dac) else {
                throw CoreAudioError.invalidPropertyData("Original physical output not available")
            }
            guard (try? devices.defaultID()) == (claiming ? dac : receiver) else {
                throw OutputChangeError.sourceChanged
            }
            if !claiming {
                let target = OutputControls(id: dac, uid: physical, io: devices.controls)
                let slider = OutputControls(id: receiver, uid: virtual, io: devices.controls)
                guard VirtualReceiverManager.applyReductions(target, slider, reference: referenceLevel, leaving: true, current: {
                    (try? self.devices.defaultID()) == receiver && self.devices.isReceiver(receiver, virtual)
                }) else { throw CoreAudioError.invalidPropertyData("Output reduction not confirmed") }
            }
            try base.change(from: from, to: to)
            if !claiming { acceptedUID = to }
        }
    }

    private let output: CheckedOutput
    private let store: RouteRecoveryStore
    var retiredWithoutRestoring: Bool { store.retiredWithoutRestoring }

    init(devices: ReceiverDevices, output: any DefaultOutputAccess,
         makeStore: (any DefaultOutputAccess) -> RouteRecoveryStore) {
        let checked = CheckedOutput(base: output, devices: devices)
        self.output = checked
        store = makeStore(checked)
    }

    func activate(physical: String, virtual: String) throws {
        output.claiming = true
        defer { output.claiming = false }
        try store.activate(physical: physical, virtual: virtual)
    }

    func restoreOutcome(referenceLevel: Float?, observedPhysicalUID: String?) -> (RouteRecoveryStore.RestoreOutcome, acceptedUID: String?) {
        output.referenceLevel = referenceLevel
        // A previous rejection may be an unconfirmed reduction. A restarted process
        // has no slider baseline and must not silently retry at the old DAC level.
        let outcome = store.restoreOutcome(allowRejectedRetry: referenceLevel != nil, observedPhysicalUID: observedPhysicalUID)
        guard outcome == .resolved else { return (outcome, nil) }
        defer { output.acceptedUID = nil }
        return (outcome, output.acceptedUID)
    }

    func relinquishOutcome() -> RouteRecoveryStore.RestoreOutcome {
        output.acceptedUID = nil
        return store.relinquishOutcome()
    }
}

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
    let transport: (AudioDeviceID) -> UInt32?

    // Automatic Atmos routing only. Names alone cannot rule out a renamed virtual device.
    func hasPhysicalTransport(_ id: AudioDeviceID) -> Bool {
        guard let type = transport(id) else { return false }
        switch type {
        case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypePCI,
             kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeThunderbolt,
             kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort,
             kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return true
        default: return false
        }
    }

    func uniqueID(_ uid: String) -> AudioDeviceID? {
        let matches = ids().filter { controls.uid($0) == uid }
        return matches.count == 1 ? matches.first : nil
    }

    func isReceiver(_ id: AudioDeviceID, _ uid: String) -> Bool {
        id != kAudioObjectUnknown && uid == VirtualReceiverManager.preferredBlackHole16UID &&
            channels(id, kAudioObjectPropertyScopeInput) == 16 &&
            channels(id, kAudioObjectPropertyScopeOutput) == 16 && controls.uid(id) == uid
    }

    func isPhysical(_ id: AudioDeviceID, _ uid: String) -> Bool {
        guard id != kAudioObjectUnknown, !uid.isEmpty, uid != VirtualReceiverManager.preferredBlackHole16UID,
              !uid.contains("AudioStage.aggregate"), let name = try? name(id), !name.isEmpty,
              !name.localizedCaseInsensitiveContains("BlackHole"),
              channels(id, kAudioObjectPropertyScopeOutput) > 0 else { return false }
        return controls.uid(id) == uid
    }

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
        }, layoutMatches: hasAtmosLayout, transport: { id in
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var transport: UInt32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: transport))
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport) == noErr,
                  size == MemoryLayout<UInt32>.size else { return nil }
            return transport
        })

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
        let recovery = ReceiverJournal(devices: .system, output: SystemDefaultOutput()) { RouteRecoveryStore(output: $0) }
        self.init(listeners: ListenerRegistry(), recovery: recovery, devices: .system)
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
    // Survives session revocation until the lease is retired, including a rejected restore.
    private var sliderReference: Float?
    /// The user asked for silence and the DAC did not follow.
    var onMuteFailure: () -> Void = {}
    /// Playback continues; the caller retries a few times and then says so once.
    var onVolumeFailure: () -> Void = {}
    private var listenerGeneration: UInt64 = 0
    private var awaitingPhysicalCheck = true

    func beginPhysicalSession() {
        awaitingPhysicalCheck = true
        removeVolumeListeners()
        mirror = VolumeMirror()
        seededLevel = nil
    }

    func matchesRoute(_ physical: OutputControls) -> Bool {
        guard !requiresOutputChoice, !hasUnresolvedRecovery,
              handoffTarget.map({ $0.id == physical.id && $0.uid == physical.uid }) ?? true,
              isPhysical(physical.id, physical.uid),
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
        Self.applyReductions(physical, slider, reference: sliderReference) { matchesRoute(physical) }
    }

    fileprivate static func applyReductions(_ physical: OutputControls, _ slider: OutputControls,
                                            reference: Float?, leaving: Bool = false, current: () -> Bool) -> Bool {
        guard let mute = slider.value(.mute), let level = slider.value(.volume) else { return false }
        if mute == 1 {
            guard current() else { return false }
            if leaving && !physical.hasMute {
                // Such a DAC can never be muted, and waiting for it would strand the Mac on the
                // receiver. Zero volume is equally silent. With neither, it plays as macOS would.
                guard !physical.hasVolume || physical.apply(.volume, 0) else { return false }
            } else {
                guard physical.apply(.mute, 1, reductionsOnly: true) else { return false }
            }
        }
        if let reference, level < reference {
            guard current(), physical.protect(ceiling: min(level, 0.66), previous: [:]) != nil else { return false }
        }
        return current() && slider.value(.mute) == mute && slider.value(.volume) == level
    }

    private func seed(_ physical: OutputControls, _ slider: OutputControls) -> Bool {
        let hasMute = physical.hasMute
        let mute = physical.value(.mute)
        // A mute left over from an earlier session has nothing to follow on this DAC.
        if !hasMute, slider.value(.mute) == 1 { _ = slider.apply(.mute, 0) }
        guard !hasMute || mute != nil, let level = physical.levels()?.values.min(),
              mirror.seed(from: physical, to: slider),
              let actual = slider.value(.volume), abs(actual - level) <= 0.02 else { return false }
        // A mute readback failure must not erase a confirmed volume baseline on retry.
        seededLevel = actual
        sliderReference = actual
        return slider.value(.mute) == (mute ?? 0) && (!hasMute || physical.value(.mute) == mute)
    }

    func enableVerifiedMirror() { awaitingPhysicalCheck = false }

    func allowsClockChange(_ physical: OutputControls, receiver: VirtualReceiverDevice) -> Bool {
        devices.uniqueID(physical.uid) == physical.id && devices.hasPhysicalTransport(physical.id) &&
            devices.uniqueID(receiver.uid) == receiver.id && isCurrentReceiver(receiver) && matchesRoute(physical)
    }

    /// For a DAC whose level cannot be read or written. Its loudness is not ours to judge,
    /// but a mute the user already asked for still counts.
    func acceptUnverifiedOutput(_ physical: OutputControls) -> Bool {
        guard matchesRoute(physical) else { return false }
        guard let virtual = engagedVirtualDevice else { return !isEngaged }
        // A new session on the same route drops the listener that later volume keys need.
        if listenerRegistry.monitoredDeviceID != virtual.id { attachVolumeListeners(to: virtual.id) }
        let slider = controls(virtual.id, virtual.uid)
        guard listenerRegistry.monitoredDeviceID == virtual.id, let muted = slider.value(.mute),
              muted == 0 || physical.apply(.mute, 1, reductionsOnly: true),
              let level = slider.value(.volume) else { return false }
        // Once the levels agree, volume keys must work in both directions again.
        if physical.apply(.volume, level, reductionsOnly: true), physical.hasVolume, seed(physical, slider) {
            awaitingPhysicalCheck = false
        } else {
            sliderReference = level
        }
        return matchesRoute(physical)
    }

    /// Repeat a reduction the DAC did not follow. True once there is nothing left to do.
    func retryReduction(giveUp: Bool = false) -> Bool {
        guard isEngaged, let virtual = engagedVirtualDevice, let uid = savedPhysicalOutputUID,
              let reference = sliderReference,
              let level = controls(virtual.id, virtual.uid).value(.volume), level < reference else { return true }
        let physical = controls(savedPhysicalOutputID, uid)
        guard matchesRoute(physical) else { return true }
        let done = physical.apply(.volume, awaitingPhysicalCheck ? min(level, 0.66) : level, reductionsOnly: true)
        // Leaving a permanent debt here would block restoring the DAC as default output later.
        if done || giveUp { sliderReference = level }
        return done
    }

    func canReleaseToSelectedOutput(_ device: OutputDeviceInfo) -> Bool {
        !isEngaged && devices.uniqueID(device.uid) == device.id && isPhysical(device.id, device.uid) &&
            (try? devices.defaultID()) == device.id
    }

    /// A default notification carries no evidence of who selected the device.
    /// A retired lease must not authorize processing, even after another empty check.
    private(set) var requiresOutputChoice = false

    private var handoffTarget: OutputDeviceInfo?

    func requireOutputChoice() {
        handoffTarget = nil
        requiresOutputChoice = true
    }

    /// Clock negotiation may change the rate, never the identity that was confirmed.
    func validateHandoff(_ device: OutputDeviceInfo?) -> Bool {
        guard let target = handoffTarget else { return true }
        guard let device, device.id == target.id, device.uid == target.uid, canReleaseToSelectedOutput(device) else {
            requireOutputChoice()
            return false
        }
        return true
    }

    func finishHandoff() { handoffTarget = nil }

    func fallbackCandidate() -> OutputDeviceInfo? {
        guard requiresOutputChoice || recoveryOutcome == .needsAttention, !isEngaged,
              let id = try? devices.defaultID(), let output = try? devices.output(id), output.id == id,
              canReleaseToSelectedOutput(output) else { return nil }
        return output
    }

    /// Follow the output macOS is using now. A lost DAC is held silent before this point.
    func followCurrentOutput() -> OutputDeviceInfo? {
        guard let candidate = fallbackCandidate() else { return nil }
        if hasUnresolvedRecovery {
            requireOutputChoice()
            disengageWithoutRestoringDefault()
            guard !hasUnresolvedRecovery, fallbackCandidate() == candidate else { return nil }
        }
        handoffTarget = candidate
        requiresOutputChoice = false
        return candidate
    }

    private(set) var isEngaged: Bool = false
    private(set) var savedPhysicalOutputUID: String?
    private(set) var savedPhysicalOutputID: AudioDeviceID = kAudioObjectUnknown
    private(set) var engagedVirtualDevice: VirtualReceiverDevice?

    /// The output behind the receiver when it is a Bluetooth one.
    var engagedBluetoothOutput: String? {
        guard isEngaged, let type = devices.transport(savedPhysicalOutputID),
              type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE else { return nil }
        return savedPhysicalOutputUID
    }

    /// macOS drops AirPlay as soon as it stops being the default output, and Atmos has to make the
    /// receiver the default. So it must not even be tried there.
    func refusesAtmos(_ id: AudioDeviceID) -> Bool {
        devices.transport(id) == kAudioDeviceTransportTypeAirPlay
    }

    /// Cheap point check for callers holding a receiver across a clock or graph transition.
    func isCurrentReceiver(_ receiver: VirtualReceiverDevice) -> Bool {
        receiver.inputChannels == 16 && receiver.outputChannels == 16 && devices.isReceiver(receiver.id, receiver.uid)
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
        devices.isPhysical(id, uid)
    }

    /// Resolves the true physical output device, even while `BlackHole 16ch` is currently set
    /// as macOS's default output device.
    func resolveRealPhysicalOutputDevice(preferredUIDs: Set<String> = []) -> OutputDeviceInfo? {
        guard !hasUnresolvedRecovery else { return nil }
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

    private(set) var recoveryOutcome: RouteRecoveryStore.RestoreOutcome = .resolved
    var hasUnresolvedRecovery: Bool { recoveryOutcome != .resolved }
    /// Snapshot for this check only. An empty or retired lease is not evidence of restoration.
    private(set) var confirmedRestoredOutput: OutputDeviceInfo?

    func recoverIfStuckOnVirtualDeviceAtLaunch() { recheckRecovery() }

    /// The DAC kept refusing a reduction. It already played at this level, so handing the Mac
    /// back is no louder than before, while staying here leaves it silent.
    func abandonPendingReduction() {
        guard !isEngaged, hasUnresolvedRecovery, sliderReference != nil, let receiver = findVirtualReceiverDevice(),
              let level = controls(receiver.id, receiver.uid).value(.volume) else { return }
        sliderReference = level
    }

    /// Safe to repeat: an accepted change is never resubmitted, only observed again.
    @discardableResult func recheckRecovery(observedPhysicalUID: String? = nil) -> RouteRecoveryStore.RestoreOutcome {
        guard !isEngaged else { return recoveryOutcome }
        let wasUnresolved = hasUnresolvedRecovery
        let (outcome, acceptedUID) = recovery.restoreOutcome(referenceLevel: sliderReference, observedPhysicalUID: observedPhysicalUID)
        if outcome == .resolved { sliderReference = nil }
        recoveryOutcome = outcome
        confirmedRestoredOutput = nil
        if outcome == .resolved, let uid = acceptedUID, let id = try? devices.defaultID(),
           devices.uniqueID(uid) == id, let output = try? devices.output(id), output.id == id,
           output.uid == uid, isPhysical(id, uid), devices.hasPhysicalTransport(id),
           (try? devices.defaultID()) == id {
            confirmedRestoredOutput = output
            requiresOutputChoice = false
        } else if outcome == .resolved && (wasUnresolved || recovery.retiredWithoutRestoring) {
            requireOutputChoice()
        }
        return outcome
    }

    func restorePhysicalOutputFromUnengagedVirtual() -> OutputDeviceInfo? {
        guard !isEngaged, recheckRecovery() == .resolved else { return nil }
        return confirmedRestoredOutput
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
        guard matchesRoute(physical), devices.hasPhysicalTransport(physical.id), isCurrentReceiver(virtualDevice) else {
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
            sliderReference = nil
            if canSeed {
                guard seed(physical, controls(virtualDevice.id, virtualDevice.uid)),
                      matchesRoute(physical), isCurrentReceiver(virtualDevice) else {
                    throw CoreAudioError.invalidPropertyData("Virtual volume not confirmed")
                }
            } else {
                guard let initial = controls(virtualDevice.id, virtualDevice.uid).value(.volume) else {
                    throw CoreAudioError.invalidPropertyData("Virtual volume unavailable")
                }
                sliderReference = initial
            }
        }
    }

    /// Phase 2 (RIGHT AFTER `AudioDeviceStart` on the Aggregate Device):
    /// Attaches live volume/mute mirror listeners and switches macOS Default Output Device to `BlackHole 16ch`.
    func activateDefaultOutput(
        virtualDevice: VirtualReceiverDevice,
        physicalOutput: OutputDeviceInfo
    ) throws {
        guard matchesRoute(controls(physicalOutput.id, physicalOutput.uid)), devices.hasPhysicalTransport(physicalOutput.id),
              isCurrentReceiver(virtualDevice), devices.layoutMatches(virtualDevice.id) else {
            throw CoreAudioError.invalidPropertyData("Output changed during startup")
        }
        confirmedRestoredOutput = nil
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
            clearEngagement()
            recheckRecovery()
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
        // A fixed-level DAC can never follow, so do not strand the Mac on the receiver for it.
        // An adjustable one must come down first, or restoring it would jump in loudness.
        if let uid = savedPhysicalOutputUID, !controls(savedPhysicalOutputID, uid).hasVolume {
            _ = retryReduction(giveUp: true)
        }
        removeVolumeListeners()
        clearEngagement()
        recheckRecovery()
    }

    /// Latch departure at the first observed external default, before notification
    /// coalescing. Losing ownership never implies consent to process a fallback.
    func observeExternalDefault() {
        guard isEngaged else { return }
        requireOutputChoice()
        disengageWithoutRestoringDefault()
    }

    /// Clears engaged tracking without forcing a default-device change (used when the user
    /// explicitly switched macOS Default Output to another real physical device in Control Center).
    func disengageWithoutRestoringDefault() {
        removeVolumeListeners()
        confirmedRestoredOutput = nil
        recoveryOutcome = recovery.relinquishOutcome()
        if !hasUnresolvedRecovery { sliderReference = nil }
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
        guard matchesRoute(destination) else { return }
        let value = source.value(control)
        if control != .volume || seededLevel != nil {
            mirror.changed(control, from: source, to: destination, protecting: awaitingPhysicalCheck)
        }
        // Only verify the notified control. A mute notice must not move a stale slider.
        if let value, matchesRoute(destination) {
            switch control {
            case .mute:
                if value == 0 || destination.apply(.mute, 1, reductionsOnly: true) { return }
            case .volume:
                if let reference = sliderReference, value < reference {
                    let ceiling = awaitingPhysicalCheck ? min(value, 0.66) : value
                    if destination.apply(.volume, ceiling, reductionsOnly: true) {
                        sliderReference = value
                        return
                    }
                } else {
                    sliderReference = value
                    return
                }
            }
        }
        if control == .volume {
            onVolumeFailure()
        } else {
            awaitingPhysicalCheck = true
            onMuteFailure()
        }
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
