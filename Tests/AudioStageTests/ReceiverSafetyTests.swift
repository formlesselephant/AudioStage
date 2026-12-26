import CoreAudio
import Testing
@testable import AudioStage

@MainActor @Suite struct ReceiverSafetyTests {
    private struct State: Equatable {
        var volume: Float
        var mute: Float = 0
    }

    private final class Ports: OutputControlIO {
        var ids: [AudioDeviceID: String] = [11: "DAC", 22: "BlackHole16ch_UID", 33: "other"]
        var physical = State(volume: 0.6)
        var virtual = State(volume: 0)
        var writes: [AudioDeviceID] = []
        var unreadable: AudioDeviceID?
        var ignoreWrites: AudioDeviceID?
        var dacMute = true
        var muteReadFails = false
        var reads = 0
        func uid(_ id: AudioDeviceID) -> String? { ids[id] }
        func has(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            element == 0 && ids[id] != nil && (id != 11 || control != .mute || dacMute)
        }
        func writable(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            has(id, control, element)
        }
        func read(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Float? {
            reads += 1
            if id == 11 && control == .mute && muteReadFails { return nil }
            guard id != unreadable, has(id, control, element) else { return nil }
            let state = id == 11 ? physical : virtual
            return control == .volume ? state.volume : state.mute
        }
        func write(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32, _ value: Float) -> Bool {
            writes.append(id)
            guard writable(id, control, element) else { return false }
            if id == ignoreWrites { return true }
            let key = control == .volume ? \State.volume : \State.mute
            if id == 11 { physical[keyPath: key] = value } else { virtual[keyPath: key] = value }
            return true
        }
    }

    @MainActor private final class Rig: ReceiverListenerIO, ReceiverRecovery {
        let io = Ports()
        let dac = OutputDeviceInfo(id: 11, uid: "DAC", name: "DAC", sampleRate: 96000, availableSampleRates: [96000])
        let receiver = VirtualReceiverDevice(id: 22, uid: "BlackHole16ch_UID", name: "BlackHole 16ch",
                                             inputChannels: 16, outputChannels: 16)
        var physical: OutputControls { OutputControls(id: 11, uid: "DAC", io: io) }
        var inputs = 16, outputs = 16
        var dacName = "DAC"
        var current: AudioDeviceID = 11
        var monitoredDeviceID: AudioDeviceID = 0
        var callbacks: [@MainActor @Sendable (OutputControl) -> Void] = []
        var layouts: [AudioDeviceID] = []
        var activations = 0
        var afterLayout: () -> Void = {}
        var confirmActivation = true
        var layoutConfirmed = true

        func make() -> VirtualReceiverManager {
            let devices = ReceiverDevices(controls: io, ids: { [11, 33, 22, 44] },
                name: { $0 == 11 || $0 == 44 ? self.dacName : "BlackHole 16ch" },
                channels: { id, scope in
                    if id == 11 || id == 44 { return 2 }
                    if id == 33 { return 16 }
                    return scope == kAudioObjectPropertyScopeInput ? self.inputs : self.outputs
                }, defaultID: { self.current }, output: { id in
                    if id == 11 { return self.dac }
                    return OutputDeviceInfo(id: id, uid: try #require(self.io.uid(id)), name: id == 44 ? "DAC" : "BlackHole 16ch",
                                            sampleRate: 96000, availableSampleRates: [96000])
                }, rate: { _ in 96000 }, layout: { id in self.layouts.append(id); self.afterLayout() },
                layoutMatches: { id in id == 22 && self.layoutConfirmed })
            return VirtualReceiverManager(listeners: self, recovery: self, devices: devices)
        }
        func prepare(_ manager: VirtualReceiverManager, seed: Bool = true) throws {
            try manager.prepareVirtualDeviceBeforeAggregate(canSeed: seed, virtualDevice: receiver,
                                                            physicalOutput: dac, sampleRate: 96000)
        }
        func engage(_ manager: VirtualReceiverManager, seed: Bool = true) throws {
            try prepare(manager, seed: seed)
            try manager.activateDefaultOutput(virtualDevice: receiver, physicalOutput: dac)
        }
        func attach(to id: AudioDeviceID, deliver: @escaping @MainActor @Sendable (OutputControl) -> Void) {
            monitoredDeviceID = id
            callbacks.append(deliver)
        }
        func removeAll() { monitoredDeviceID = 0 }
        func activate(physical: String, virtual: String) throws {
            activations += 1
            if confirmActivation { current = 22 }
        }
        func restore() -> Bool { current = 11; return true }
        func relinquish() { Issue.record("Unexpected relinquish") }
    }

    @Test func exactReceiverOnlyAndNoPhysicalFallback() throws {
        let rig = Rig(), manager = rig.make()
        #expect(manager.findVirtualReceiverDevice() == rig.receiver)
        #expect(manager.resolveRealPhysicalOutputDevice() == rig.dac)
        rig.current = 33
        #expect(manager.isVirtualReceiverUID("other"))
        #expect(manager.resolveRealPhysicalOutputDevice() == nil)
        rig.current = 11
        let impostor = VirtualReceiverDevice(id: 33, uid: "other", name: "BlackHole 16ch", inputChannels: 16, outputChannels: 16)
        #expect(!manager.isCurrentReceiver(impostor))
        #expect(throws: (any Error).self) {
            try manager.prepareVirtualDeviceBeforeAggregate(canSeed: true, virtualDevice: impostor,
                                                            physicalOutput: rig.dac, sampleRate: 96000)
        }
        #expect(throws: (any Error).self) { try manager.activateDefaultOutput(virtualDevice: impostor, physicalOutput: rig.dac) }
        rig.io.ids[22] = nil
        #expect(manager.findVirtualReceiverDevice() == nil)
        rig.io.ids[22] = rig.receiver.uid
        for pair in [(12, 16), (16, 12), (16, 32), (0, 16)] {
            (rig.inputs, rig.outputs) = pair
            #expect(manager.findVirtualReceiverDevice() == nil)
            #expect(throws: (any Error).self) { try rig.prepare(manager) }
            #expect(throws: (any Error).self) {
                try manager.activateDefaultOutput(virtualDevice: rig.receiver, physicalOutput: rig.dac)
            }
        }
        #expect(rig.layouts.isEmpty && rig.activations == 0 && rig.io.writes.isEmpty)
    }

    @Test func heldEndpointsMustStillMatch() throws {
        for replacement in 0...3 {
            let rig = Rig(), manager = rig.make()
            try rig.engage(manager)
            try #require(rig.layouts == [22] && rig.activations == 1 && manager.matchesRoute(rig.physical))
            let callback = try #require(rig.callbacks.last)
            switch replacement {
            case 0: rig.io.ids[22] = "reused"
            case 1: rig.outputs = 15
            case 2: rig.io.ids[11] = "reused"
            default: rig.dacName = "BlackHole 16ch"
            }
            rig.io.writes.removeAll()
            rig.io.virtual.volume = 0.2
            callback(.volume)
            #expect(!manager.matchesRoute(rig.physical))
            #expect(!manager.finishPhysicalCheck(rig.physical))
            #expect(throws: (any Error).self) { try rig.prepare(manager) }
            #expect(throws: (any Error).self) {
                try manager.activateDefaultOutput(virtualDevice: rig.receiver, physicalOutput: rig.dac)
            }
            #expect(rig.layouts == [22] && rig.activations == 1 && rig.io.writes.isEmpty)
        }
    }

    @Test func reconnectedUIDDoesNotInheritListener() throws {
        let rig = Rig(), manager = rig.make()
        rig.io.physical.volume = 0
        try rig.engage(manager)
        try #require(manager.finishPhysicalCheck(rig.physical))
        manager.enableVerifiedMirror()
        let old = try #require(rig.callbacks.last)
        rig.io.virtual.volume = 0.2
        old(.volume)
        #expect(rig.io.physical.volume == 0.2)
        rig.io.ids[11] = "reused"
        rig.io.ids[44] = "DAC"
        #expect(manager.resolveRealPhysicalOutputDevice()?.id == 44)
        let reads = rig.io.reads
        old(.volume)
        #expect(rig.io.reads == reads && rig.monitoredDeviceID == 0)
    }

    @Test func postWriteChecks() throws {
        let rig = Rig(), manager = rig.make()
        rig.afterLayout = { [weak rig] in rig?.inputs = 12 }
        #expect(throws: (any Error).self) { try rig.prepare(manager) }
        #expect(rig.io.writes.isEmpty)
        rig.inputs = 16
        rig.afterLayout = {}
        rig.layoutConfirmed = false
        #expect(throws: (any Error).self) { try rig.prepare(manager) }
        #expect(rig.io.writes.isEmpty)
        rig.layoutConfirmed = true
        rig.io.ignoreWrites = 22
        rig.io.virtual.volume = 0
        #expect(throws: (any Error).self) { try rig.prepare(manager) }
        rig.io.ignoreWrites = nil
        try rig.prepare(manager)
        rig.confirmActivation = false
        #expect(throws: (any Error).self) {
            try manager.activateDefaultOutput(virtualDevice: rig.receiver, physicalOutput: rig.dac)
        }
        #expect(!manager.isEngaged && rig.callbacks.isEmpty)
    }

    @Test func reductionsSurviveListenerRollover() throws {
        for early in [false, true] {
            for target in [State(volume: 0.05), State(volume: 0.6, mute: 1), State(volume: 0, mute: 1)] {
                let rig = Rig(), manager = rig.make()
                try rig.engage(manager)
                try #require(rig.io.virtual == rig.io.physical)
                let old = try #require(rig.callbacks.last)
                rig.io.writes.removeAll()
                rig.io.virtual = target
                if early { old(.mute); old(.volume) }
                if target.volume == 0 { try rig.prepare(manager) }
                try #require(manager.finishPhysicalCheck(rig.physical))
                #expect(rig.io.physical == target && rig.io.virtual == target)
                #expect(!rig.io.writes.contains(22))
                let current = try #require(rig.callbacks.last)
                manager.enableVerifiedMirror()
                rig.io.virtual.volume = 0.4
                let before = rig.io.reads
                old(.volume)
                #expect(rig.io.reads == before)
                current(.volume)
                #expect(rig.io.physical == State(volume: 0.4, mute: target.mute))
                manager.restoreRealOutputIfEngaged()
                rig.io.virtual.volume = 0.9
                current(.volume)
                #expect(rig.io.physical.volume == 0.4 && rig.monitoredDeviceID == 0)
            }
        }
    }

    @Test func unseededZeroIsNotAUserReduction() throws {
        let rig = Rig(), manager = rig.make()
        try rig.engage(manager, seed: false)
        let callback = try #require(rig.callbacks.last)
        callback(.volume)
        #expect(manager.finishPhysicalCheck(rig.physical))
        #expect(rig.io.physical.volume == 0.6 && rig.io.virtual.volume == 0.6)
        #expect(!rig.io.writes.contains(11))
    }

    @Test func muteCapabilityAndProtectedChanges() throws {
        let rig = Rig(), manager = rig.make()
        rig.io.dacMute = false
        try rig.engage(manager)
        #expect(manager.finishPhysicalCheck(rig.physical))
        rig.io.virtual.mute = 1
        #expect(!manager.finishPhysicalCheck(rig.physical))
        rig.io.dacMute = true
        rig.io.muteReadFails = true
        #expect(!manager.finishPhysicalCheck(rig.physical))
        rig.io.muteReadFails = false
        #expect(manager.finishPhysicalCheck(rig.physical))
        #expect(rig.io.physical.mute == 1)
        rig.io.virtual = State(volume: 1)
        try rig.prepare(manager)
        #expect(manager.finishPhysicalCheck(rig.physical))
        #expect(rig.io.physical == State(volume: 0.6, mute: 1))
        #expect(rig.io.virtual == rig.io.physical)
    }

    @Test func unknownOrIgnoredReductionCannotAuthorize() throws {
        let rig = Rig(), manager = rig.make()
        try rig.engage(manager)
        rig.io.virtual.mute = 1
        rig.io.unreadable = 22
        #expect(!manager.finishPhysicalCheck(rig.physical))
        rig.io.unreadable = nil
        rig.io.ignoreWrites = 11
        #expect(!manager.finishPhysicalCheck(rig.physical))
        #expect(rig.io.virtual.mute == 1)
        rig.io.ignoreWrites = nil
        #expect(manager.finishPhysicalCheck(rig.physical))
        #expect(rig.io.physical.mute == 1)
    }
}
