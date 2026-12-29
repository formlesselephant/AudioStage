import CoreAudio
import Foundation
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
        var fixedLevel: AudioDeviceID?
        /// The built-in jack stores decibels, so 0.375 reads back as 0.37500003.
        var rounds = false
        /// Accepts a write but reports the old value until it settles.
        var isSlow = false
        var settle: [() -> Void] = []
        var dacMute = true
        var muteReadFails = false
        var reads = 0
        func uid(_ id: AudioDeviceID) -> String? { ids[id] }
        func has(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            element == 0 && ids[id] != nil && (id != 11 || control != .mute || dacMute)
        }
        func writable(_ id: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            has(id, control, element) && !(id == fixedLevel && control == .volume)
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
            let value = rounds && control == .volume ? value.nextUp : value
            if id == 11 && isSlow { settle.append { self.physical[keyPath: key] = value }; return true }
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

        var changes: [String] = []
        var delay = false
        var reject = false
        var sourceChanged = false
        var transport: UInt32? = kAudioDeviceTransportTypeUSB

        private struct Output: DefaultOutputAccess {
            let rig: Rig
            func current() throws -> String {
                guard let uid = rig.io.uid(rig.current) else { throw CocoaError(.fileReadUnknown) }
                return uid
            }
            func change(from: String, to: String) throws {
                guard !rig.sourceChanged, try current() == from else { throw OutputChangeError.sourceChanged }
                rig.changes.append(to)
                guard !rig.reject, let id = rig.io.ids.first(where: { $0.value == to })?.key else {
                    throw CocoaError(.fileNoSuchFile)
                }
                if !rig.delay { rig.current = id }
            }
        }

        func make(journal: URL? = nil) -> VirtualReceiverManager {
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
                layoutMatches: { id in id == 22 && self.layoutConfirmed },
                transport: { id in id == 11 || id == 44 ? self.transport : kAudioDeviceTransportTypeVirtual })
            if let journal {
                let recovery = ReceiverJournal(devices: devices, output: Output(rig: self)) {
                    RouteRecoveryStore(url: journal, output: $0)
                }
                return VirtualReceiverManager(listeners: self, recovery: recovery, devices: devices)
            }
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
        func restoreOutcome(referenceLevel: Float?, observedPhysicalUID: String?) -> (RouteRecoveryStore.RestoreOutcome, acceptedUID: String?) {
            current = 11
            return (.resolved, dac.uid)
        }
        func relinquishOutcome() -> RouteRecoveryStore.RestoreOutcome {
            Issue.record("Unexpected relinquish")
            return .needsAttention
        }
    }

    @Test func clockRechecksBothEndpointsBeforeNegotiation() {
        let rig = Rig(), manager = rig.make()
        #expect(manager.allowsClockChange(rig.physical, receiver: rig.receiver))
        rig.inputs = 2
        #expect(!manager.allowsClockChange(rig.physical, receiver: rig.receiver))
        rig.inputs = 16
        rig.transport = kAudioDeviceTransportTypeVirtual
        #expect(!manager.allowsClockChange(rig.physical, receiver: rig.receiver))
        rig.transport = kAudioDeviceTransportTypeUSB
        rig.io.ids[44] = "DAC"
        #expect(!manager.allowsClockChange(rig.physical, receiver: rig.receiver))
    }

    @Test func unverifiedOutputHonorsPendingMuteAndNeverWritesAFixedDAC() throws {
        let rig = Rig(), manager = rig.make()
        try rig.engage(manager)
        rig.io.virtual = State(volume: 0.25, mute: 1)
        rig.io.ignoreWrites = 11
        #expect(!manager.acceptUnverifiedOutput(rig.physical))
        rig.io.ignoreWrites = nil
        #expect(manager.acceptUnverifiedOutput(rig.physical))
        #expect(rig.io.physical == rig.io.virtual)
        let fixed = Rig(), other = fixed.make()
        try fixed.engage(other, seed: false)
        fixed.io.unreadable = 11
        #expect(other.acceptUnverifiedOutput(fixed.physical))
        #expect(fixed.io.writes.isEmpty)
    }

    @Test func releaseWaitsForPendingReductionsEvenAfterSessionInvalidation() throws {
        for target in [State(volume: 0.1), State(volume: 0.6, mute: 1)] {
            try IsolatedFixture.withDirectory { root in
                let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
                try rig.engage(manager)
                rig.io.virtual = target
                rig.io.ignoreWrites = 11
                manager.beginPhysicalSession()
                manager.restoreRealOutputIfEngaged()
                #expect(manager.hasUnresolvedRecovery && rig.current == 22)
                #expect(rig.changes == [rig.receiver.uid])
                rig.io.ignoreWrites = nil
                #expect(manager.recheckRecovery() == .resolved)
                #expect(rig.io.physical == target && rig.current == 11)
                #expect(rig.changes == [rig.receiver.uid, "DAC"])
            }
        }
    }

    @Test func rejectedReductionCannotBeForgottenAcrossRestart() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), file = root.appendingPathComponent("lease.json")
            let manager = rig.make(journal: file)
            try rig.engage(manager)
            rig.io.virtual.volume = 0.15
            rig.io.ignoreWrites = 11
            manager.restoreRealOutputIfEngaged()
            try #require(manager.recoveryOutcome == .retryable)
            let reopened = rig.make(journal: file)
            reopened.recoverIfStuckOnVirtualDeviceAtLaunch()
            #expect(reopened.recoveryOutcome == .needsAttention)
            #expect(rig.current == 22 && rig.changes == [rig.receiver.uid])
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func liveMuteFailureRevokesPermission() throws {
        for missing in [true, false] {
            let rig = Rig(), manager = rig.make()
            rig.io.dacMute = !missing
            try rig.engage(manager)
            try #require(manager.finishPhysicalCheck(rig.physical))
            manager.enableVerifiedMirror()
            var revoked = false
            manager.onMuteFailure = { revoked = true }
            manager.onVolumeFailure = { Issue.record("Mute reported as volume") }
            rig.io.muteReadFails = !missing
            rig.io.virtual.mute = 1
            let deliver = try #require(rig.callbacks.last)
            deliver(.mute)
            #expect(revoked)
            #expect(!manager.acceptUnverifiedOutput(rig.physical))
        }
    }

    @Test func unverifiedSliderFallNeverBlocksPlayback() throws {
        let rig = Rig(), manager = rig.make()
        rig.io.virtual.volume = 0.7
        try rig.engage(manager, seed: false)
        rig.io.virtual.volume = 0.15
        rig.io.ignoreWrites = 11
        #expect(manager.acceptUnverifiedOutput(rig.physical))
        rig.io.ignoreWrites = nil
        #expect(manager.acceptUnverifiedOutput(rig.physical))
        #expect(rig.io.physical.volume == 0.15)
    }

    /// Recorded on a headphone jack: 0.4375 to 0.375 was taken for an ignored write, which muted
    /// playback, showed the warning, blocked volume keys and refused to leave BlackHole.
    @Test func roundedReadbackIsNotAFailedWrite() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            rig.io.rounds = true
            rig.io.physical.volume = Float(0.125).nextUp
            rig.io.virtual.volume = Float(0.125).nextUp
            try rig.engage(manager)
            for _ in 0..<2 { try #require(manager.finishPhysicalCheck(rig.physical)) }
            manager.enableVerifiedMirror()
            manager.onMuteFailure = { Issue.record("Playback was muted") }
            manager.onVolumeFailure = { Issue.record("A followed change was reported as failed") }
            let deliver = try #require(rig.callbacks.last)
            for level: Float in [0.25, 0.3125, 0.4375, 0.375, 0.375, 0.1875, 0.125] {
                rig.io.virtual.volume = level
                deliver(.volume)
                #expect(abs(rig.io.physical.volume - level) < 0.0001)
            }
            rig.io.virtual.volume = 0.0625
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .resolved && rig.current == 11)
        }
    }

    @Test func protectionAcceptsALevelRoundedJustAboveTheCap() {
        let rig = Rig()
        rig.io.rounds = true
        rig.io.physical.volume = Float(0.66).nextUp
        #expect(rig.physical.protect(ceiling: 0.66, previous: [:]) != nil && rig.io.writes.isEmpty)
        rig.io.physical.volume = 0.67
        #expect(rig.physical.protect(ceiling: 0.66, previous: [:]) != nil && rig.io.physical.volume < 0.6601)
    }

    @Test func slowDACNeitherMutesNorStrandsTheMac() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            @MainActor func settle() { rig.io.settle.forEach { $0() }; rig.io.settle = [] }
            rig.io.physical.volume = 0.25
            try rig.engage(manager)
            try #require(manager.finishPhysicalCheck(rig.physical))
            manager.enableVerifiedMirror()
            manager.onMuteFailure = { Issue.record("Playback was muted") }
            var retries = 0
            manager.onVolumeFailure = { retries += 1 }
            rig.io.isSlow = true
            let deliver = try #require(rig.callbacks.last)
            for level: Float in [0.3, 0.35, 0.4, 0.38] {
                rig.io.virtual.volume = level
                deliver(.volume)
                settle()
            }
            #expect(rig.io.physical.volume == 0.38 && manager.retryReduction() && retries == 1)

            rig.io.virtual.volume = 0.2
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .retryable && rig.current == 22)
            settle()
            #expect(manager.recheckRecovery() == .resolved && rig.current == 11 && rig.io.physical.volume == 0.2)
        }
    }

    @Test func aDACThatNeverFollowsIsHandedBackAfterRetries() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            try #require(manager.finishPhysicalCheck(rig.physical))
            rig.io.ignoreWrites = 11
            rig.io.virtual.volume = 0.1
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recheckRecovery() == .retryable && rig.current == 22)
            manager.abandonPendingReduction()
            #expect(manager.recheckRecovery() == .resolved && rig.current == 11 && rig.io.physical.volume == 0.6)
        }
    }

    /// Muting on a DAC without a mute control used to leave the Mac on the receiver for good.
    @Test(arguments: [false, true]) func aMutedDACWithoutMuteIsHandedBack(_ fixed: Bool) throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            rig.io.dacMute = false
            try rig.engage(manager)
            if fixed { rig.io.fixedLevel = 11 }
            rig.io.virtual.mute = 1
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .resolved && rig.current == 11)
            #expect(rig.io.physical.volume == (fixed ? 0.6 : 0))
            guard !fixed else { return }
            rig.io.physical.volume = 0.3
            try rig.engage(manager)
            #expect(rig.io.virtual == State(volume: 0.3), "the old mute must not block the next session")
        }
    }

    @Test func volumeUpWorksAfterAnUnverifiedStart() throws {
        let rig = Rig(), manager = rig.make()
        rig.io.physical.volume = 0.3
        try rig.engage(manager)
        try #require(manager.acceptUnverifiedOutput(rig.physical))
        rig.io.virtual.volume = 0.4
        let deliver = try #require(rig.callbacks.last)
        deliver(.volume)
        #expect(rig.io.physical.volume == 0.4)
    }

    @Test func fixedOutputResumesAfterANewSessionOnTheSameRoute() throws {
        let rig = Rig(), manager = rig.make()
        try rig.engage(manager)
        try #require(manager.finishPhysicalCheck(rig.physical))
        rig.io.ignoreWrites = 11
        let attached = rig.callbacks.count
        manager.beginPhysicalSession()
        #expect(manager.acceptUnverifiedOutput(rig.physical))
        #expect(rig.callbacks.count > attached, "volume keys need a listener again")
    }

    @Test func interruptedReductionDoesNotStrandTheReceiver() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            try #require(manager.finishPhysicalCheck(rig.physical))
            manager.enableVerifiedMirror()
            rig.io.fixedLevel = 11
            rig.io.virtual.volume = 0.1
            let deliver = try #require(rig.callbacks.last)
            deliver(.volume)
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .resolved && rig.current == 11)
        }
    }

    @Test func failedReductionRetriesWithoutRevokingOrBlockingRestore() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            try #require(manager.finishPhysicalCheck(rig.physical))
            manager.enableVerifiedMirror()
            var failures = 0
            manager.onVolumeFailure = { failures += 1 }
            manager.onMuteFailure = { Issue.record("Playback was muted") }
            rig.io.ignoreWrites = 11
            rig.io.virtual.volume = 0.1
            let deliver = try #require(rig.callbacks.last)
            deliver(.volume)
            #expect(failures == 1 && !manager.retryReduction())
            rig.io.ignoreWrites = nil
            #expect(manager.retryReduction() && rig.io.physical.volume == 0.1)
            rig.io.ignoreWrites = 11
            rig.io.virtual.volume = 0.05
            deliver(.volume)
            #expect(!manager.retryReduction(giveUp: true) && manager.retryReduction())
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .resolved && rig.current == 11)
        }
    }

    @Test func launchChecksLegacyEndpointsBeforeWriting() throws {
        enum Endpoint: CaseIterable { case normal, wrongUID, wrongChannels, lookalike, unreadable, duplicate }
        for variant in Endpoint.allCases {
            try IsolatedFixture.withDirectory { root in
                let rig = Rig(), file = root.appendingPathComponent("lease.json")
                rig.current = variant == .wrongUID ? 33 : 22
                if variant == .wrongChannels { rig.inputs = 12 }
                if variant == .lookalike { rig.dacName = "BlackHole 16ch" }
                if variant == .unreadable { rig.transport = nil }
                if variant == .duplicate { rig.io.ids[44] = "DAC" }
                let record = """
                {"physical":"DAC","virtual":"\(try #require(rig.io.uid(rig.current)))","transaction":"\(UUID())","phase":"engaged"}
                """
                try Data(record.utf8).write(to: file, options: .withoutOverwriting)
                let manager = rig.make(journal: file)
                manager.recoverIfStuckOnVirtualDeviceAtLaunch()
                if variant == .normal {
                    #expect(rig.changes == ["DAC"] && rig.current == 11)
                    #expect(manager.recoveryOutcome == .resolved && manager.confirmedRestoredOutput == rig.dac)
                    #expect(!FileManager.default.fileExists(atPath: file.path))
                    #expect(manager.restorePhysicalOutputFromUnengagedVirtual() == nil)
                    #expect(rig.changes == ["DAC"])
                } else {
                    #expect(manager.hasUnresolvedRecovery && manager.confirmedRestoredOutput == nil)
                    #expect(rig.changes.isEmpty)
                    #expect(FileManager.default.fileExists(atPath: file.path))
                }
            }
        }
    }

    @Test func transportGatesOnlyAutomaticAtmosRouting() throws {
        let unsupported: [UInt32?] = [nil, kAudioDeviceTransportTypeUnknown, kAudioDeviceTransportTypeVirtual,
                                      kAudioDeviceTransportTypeAggregate]
        for transport in unsupported {
            try IsolatedFixture.withDirectory { root in
                let rig = Rig(), file = root.appendingPathComponent("lease.json")
                let manager = rig.make(journal: file)
                rig.transport = transport // Still named "DAC" with the exact same UID and channels.
                #expect(manager.resolveRealPhysicalOutputDevice() == rig.dac && manager.matchesRoute(rig.physical))
                #expect(throws: (any Error).self) { try rig.prepare(manager) }
                #expect(throws: (any Error).self) {
                    try manager.activateDefaultOutput(virtualDevice: rig.receiver, physicalOutput: rig.dac)
                }
                #expect(rig.layouts.isEmpty && rig.io.writes.isEmpty && rig.changes.isEmpty)
                rig.transport = kAudioDeviceTransportTypeUSB
                try rig.engage(manager)
                rig.transport = transport
                manager.restoreRealOutputIfEngaged()
                #expect(manager.recoveryOutcome == .retryable && rig.changes == [rig.receiver.uid])
                #expect(FileManager.default.fileExists(atPath: file.path))
                rig.transport = kAudioDeviceTransportTypeUSB
                #expect(manager.recheckRecovery() == .resolved && manager.confirmedRestoredOutput == rig.dac)
                #expect(rig.changes == [rig.receiver.uid, "DAC"])
            }
        }
    }

    @Test func delayedClaimBlocksSetupOnStalePhysicalDefault() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            rig.delay = true
            #expect(throws: (any Error).self) { try rig.engage(manager) }
            #expect(!manager.isEngaged && rig.current == 11)
            #expect(manager.resolveRealPhysicalOutputDevice() == nil)
            #expect(!manager.matchesRoute(rig.physical))
            #expect(throws: (any Error).self) { try rig.prepare(manager) }
            #expect(rig.layouts == [22] && rig.changes == [rig.receiver.uid])
            #expect(manager.recoveryOutcome == .pending)
            #expect(throws: (any Error).self) {
                try manager.activateDefaultOutput(virtualDevice: rig.receiver, physicalOutput: rig.dac)
            }
            rig.current = 22
            #expect(manager.recheckRecovery() == .pending)
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recheckRecovery() == .pending)
            rig.current = 11
            #expect(manager.restorePhysicalOutputFromUnengagedVirtual() == rig.dac)
            #expect(!manager.hasUnresolvedRecovery && rig.changes == [rig.receiver.uid, "DAC"])
        }
    }

    @Test(arguments: [0, 1, 2]) func currentOutputIsFollowedOnceWithoutConfirmation(_ order: Int) throws {
        try IsolatedFixture.withDirectory { root in
            let url = root.appendingPathComponent("lease.json")
            let rig = Rig(), live = rig.make(journal: url)
            try rig.engage(live)
            rig.io.ids[11] = nil
            if order == 0 { live.restoreRealOutputIfEngaged() }
            rig.io.ids[44] = "speakers"; rig.current = 44
            let manager = order == 2 ? rig.make(journal: url) : live
            switch order {
            case 0: manager.recheckRecovery()
            case 1: manager.observeExternalDefault()
            default: manager.recoverIfStuckOnVirtualDeviceAtLaunch()
            }
            #expect(manager.requiresOutputChoice)
            manager.recheckRecovery()
            rig.current = 22
            #expect(manager.followCurrentOutput() == nil)
            manager.recheckRecovery()
            #expect(rig.current == 22 && rig.changes == [rig.receiver.uid])
            rig.current = 44
            #expect(manager.followCurrentOutput()?.uid == "speakers")
            #expect(!manager.requiresOutputChoice && manager.followCurrentOutput() == nil)
            #expect(rig.current == 44 && rig.changes == [rig.receiver.uid])
        }
    }

    @Test func failedAtmosActivationDoesNotReleaseConfirmationToAnotherDefault() throws {
        let rig = Rig(), manager = rig.make()
        manager.requireOutputChoice()
        #expect(!manager.matchesRoute(rig.physical))
        #expect(manager.followCurrentOutput() == rig.dac)
        try rig.prepare(manager)
        rig.io.ids[44] = "speakers"; rig.current = 44
        #expect(throws: (any Error).self) {
            try manager.activateDefaultOutput(virtualDevice: rig.receiver, physicalOutput: rig.dac)
        }
        let speakers = try #require(manager.resolveRealPhysicalOutputDevice())
        #expect(!manager.matchesRoute(OutputControls(id: 44, uid: "speakers", io: rig.io)))
        #expect(!manager.validateHandoff(speakers))
        #expect(manager.requiresOutputChoice && rig.activations == 0 && rig.changes.isEmpty)
    }

    @Test func observedFallbackSurvivesBounceBeforeRecoveryRead() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            rig.io.ids[11] = nil
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .retryable)
            // The notification saw speakers; the HAL already reports BlackHole again.
            rig.io.ids[11] = "DAC"
            manager.recheckRecovery(observedPhysicalUID: "speakers")
            manager.recheckRecovery()
            #expect(manager.requiresOutputChoice && manager.fallbackCandidate() == nil)
            #expect(rig.current == 22 && rig.changes == [rig.receiver.uid])
        }
    }

    @Test func singleConfirmationBindsQueuedClockWorkAndWithdrawsSupersededLease() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            rig.delay = true
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .pending)
            rig.io.ids[44] = "speakers"; rig.current = 44
            manager.recheckRecovery(observedPhysicalUID: "speakers")
            #expect(manager.recoveryOutcome == .needsAttention)
            let shown = try #require(manager.fallbackCandidate())
            #expect(manager.followCurrentOutput() == shown)
            #expect(!manager.hasUnresolvedRecovery && manager.validateHandoff(shown))
            rig.current = 11
            #expect(!manager.validateHandoff(rig.dac))
            #expect(manager.requiresOutputChoice && manager.fallbackCandidate() == rig.dac)
            #expect(rig.changes == [rig.receiver.uid, "DAC"])
        }
    }

    @Test func airPlayRefusesAtmosBeforeAnyWrite() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            #expect(!manager.refusesAtmos(rig.dac.id))
            rig.transport = kAudioDeviceTransportTypeAirPlay
            #expect(manager.refusesAtmos(rig.dac.id))
            #expect(!manager.allowsClockChange(rig.physical, receiver: rig.receiver))
            #expect(throws: (any Error).self) { try rig.engage(manager) }
            #expect(rig.layouts.isEmpty && rig.changes.isEmpty && rig.activations == 0 && !manager.isEngaged)
        }
    }

    @Test func followingRequiresAUniqueNonVirtualDefault() throws {
        let rig = Rig(), manager = rig.make()
        manager.requireOutputChoice()
        rig.io.ids[44] = "DAC"
        #expect(manager.followCurrentOutput() == nil)
        rig.io.ids[44] = nil
        rig.current = 22
        #expect(manager.followCurrentOutput() == nil)
        rig.current = 11
        rig.transport = kAudioDeviceTransportTypeAirPlay
        #expect(manager.followCurrentOutput() == rig.dac && manager.validateHandoff(rig.dac))
        #expect(!manager.requiresOutputChoice && rig.changes.isEmpty && rig.activations == 0)
    }

    @Test func thirdDefaultIsNotAConfirmedRestoration() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            rig.reject = true
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .retryable)
            rig.io.ids[44] = "fallback"
            rig.current = 44
            #expect(manager.restorePhysicalOutputFromUnengagedVirtual() == nil)
            #expect(manager.recoveryOutcome == .resolved && manager.confirmedRestoredOutput == nil)
            #expect(rig.current == 44 && rig.changes == [rig.receiver.uid, "DAC"])
        }
    }

    @Test func missingOriginalCanRetryOnReconnectionOnly() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
            try rig.engage(manager)
            rig.io.ids[11] = nil
            manager.restoreRealOutputIfEngaged()
            #expect(manager.recoveryOutcome == .retryable && !manager.isEngaged && rig.monitoredDeviceID == 0)
            rig.io.ids[44] = "DAC"
            manager.restoreRealOutputIfEngaged()
            #expect(manager.resolveRealPhysicalOutputDevice() == nil && rig.changes == [rig.receiver.uid])
            #expect(manager.recheckRecovery() == .resolved && manager.confirmedRestoredOutput?.id == 44)
            #expect(rig.changes == [rig.receiver.uid, "DAC"] && rig.current == 44)
        }
    }

    @Test func outstandingOrSupersededWriteCannotReclaimFallback() throws {
        for changedAtWrite in [false, true] {
            try IsolatedFixture.withDirectory { root in
                let rig = Rig(), manager = rig.make(journal: root.appendingPathComponent("lease.json"))
                try rig.engage(manager)
                rig.delay = true
                rig.sourceChanged = changedAtWrite
                manager.restoreRealOutputIfEngaged()
                #expect(manager.recoveryOutcome == (changedAtWrite ? .needsAttention : .pending))
                let writes = rig.changes
                rig.sourceChanged = false
                rig.io.ids[44] = "fallback"
                rig.current = 44
                #expect(manager.recheckRecovery() == .needsAttention)
                #expect(manager.resolveRealPhysicalOutputDevice() == nil)
                rig.current = 22
                #expect(manager.recheckRecovery() == .needsAttention)
                manager.disengageWithoutRestoringDefault()
                #expect(!manager.hasUnresolvedRecovery && manager.confirmedRestoredOutput == nil)
                #expect(rig.changes == writes && rig.current == 22)
            }
        }
    }

    @Test func failedExplicitWithdrawalStaysBlocked() throws {
        try IsolatedFixture.withDirectory { root in
            let rig = Rig(), file = root.appendingPathComponent("lease.json")
            let manager = rig.make(journal: file)
            try rig.engage(manager)
            let held = root.appendingPathComponent("held")
            try FileManager.default.moveItem(at: file, to: held)
            try Data("unreadable".utf8).write(to: file, options: .withoutOverwriting)
            manager.disengageWithoutRestoringDefault()
            #expect(manager.recoveryOutcome == .needsAttention && !manager.isEngaged)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: held, to: file)
            #expect(manager.recheckRecovery() == .needsAttention && rig.changes == [rig.receiver.uid])
            manager.disengageWithoutRestoringDefault()
            #expect(!manager.hasUnresolvedRecovery && rig.current == 22 && rig.changes == [rig.receiver.uid])
        }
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
