import CoreAudio
import Foundation

@MainActor protocol SystemMute: AnyObject {
    func engage() -> Bool
    func release()
}

/// A muted global Tap silences every other process on every output, needs no reader,
/// and disappears with this process. Nothing is written to any device.
@MainActor final class SystemMuteTap: SystemMute {
    private let tap = ProcessTapManager()
    func engage() -> Bool { (try? tap.createTap(for: .allSystem(excludedProcessIDs: []))) != nil }
    func release() { tap.destroyTap() }
}

/// After an enabled output disappears, keep the Mac silent until it returns or the user
/// picks the current output from the menu.
@MainActor final class OutputHold {
    struct Held: Equatable {
        let uid: String
        let name: String
        /// The endpoint itself can stay listed when only its jack is unplugged.
        var viaJack = false
    }

    private let mute: any SystemMute
    private let present: @MainActor (Held) -> Bool
    private(set) var held: Held?
    private(set) var isMuting = false
    var isActive: Bool { held != nil }
    var hasReturned: Bool { held.map(present) ?? false }

    init(mute: any SystemMute = SystemMuteTap(), present: @escaping @MainActor (Held) -> Bool = OutputHold.isPresent) {
        self.mute = mute
        self.present = present
    }

    /// False means the Mac could not be silenced, so nothing is held.
    func hold(_ output: Held) -> Bool {
        guard muteSystem() else { return false }
        held = output
        return true
    }

    /// Also used across sleep, before it is known whether the output is still there.
    @discardableResult func muteSystem() -> Bool {
        if !isMuting { isMuting = mute.engage() }
        return isMuting
    }

    /// Taps do not survive a Core Audio restart.
    func renew() {
        guard isMuting else { return }
        mute.release()
        isMuting = mute.engage()
    }

    /// Ends the hold but stays silent until the replacement route is up.
    func end() { held = nil }

    func unmute() {
        guard held == nil, isMuting else { return }
        mute.release()
        isMuting = false
    }

    static func isLost(_ output: OutputDeviceInfo) -> Bool {
        !CoreAudioHelpers.getAllDeviceIDs().isEmpty && !isPresent(Held(uid: output.uid, name: output.name))
    }

    static func isPresent(_ output: Held) -> Bool {
        guard let id = CoreAudioHelpers.findDeviceID(uid: output.uid),
              flag(id, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal) != 0 else { return false }
        return !output.viaJack || flag(id, kAudioDevicePropertyJackIsConnected, kAudioObjectPropertyScopeOutput) != 0
    }

    /// Nil when the property is absent or unreadable.
    private static func flag(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector,
                             _ scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    /// The virtual receiver has no listener once its DAC is gone. Leave the Mac on its own speakers.
    static func leaveReceiver(_ devices: ReceiverDevices = .system, output: any DefaultOutputAccess = SystemDefaultOutput()) {
        guard let current = try? output.current(), current == VirtualReceiverManager.preferredBlackHole16UID else { return }
        let builtIn = devices.ids().filter {
            devices.transport($0) == kAudioDeviceTransportTypeBuiltIn && devices.channels($0, kAudioObjectPropertyScopeOutput) > 0
        }.compactMap { devices.controls.uid($0) }
        for uid in builtIn.sorted(by: { a, _ in a == "BuiltInSpeakerDevice" }) {
            if (try? output.change(from: current, to: uid)) != nil { return }
        }
    }
}
