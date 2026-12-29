import CoreAudio
import Testing
@testable import AudioStage

@MainActor @Suite("Offline Atmos clock transactions") struct AtmosClockTests {
    @MainActor final class Rig {
        var rates = [11: 44100.0, 12: 44100.0]
        var supported = [11: [44100.0,48000,96000,192000], 12: [44100.0,48000,96000,192000]]
        var writes: [String] = []
        var valid = true
        var reusedID: Int?
        var onWrite: ((Int,Double) throws -> Void)?
        let virtual = VirtualReceiverDevice(id: 12, uid: "bh", name: "virtual", inputChannels: 16, outputChannels: 16)
        func read(_ id: AudioDeviceID) -> OutputDeviceInfo {
            let i = Int(id)
            return OutputDeviceInfo(id: id, uid: reusedID == i ? "replacement" : (i == 11 ? "dac" : "bh"),
                                    name: "fake", sampleRate: rates[i]!, availableSampleRates: supported[i]!)
        }
        func run(entry: Bool = true) async -> Double? {
            let key = AtmosClock(read(11), virtual, session: 2)
            return await key.negotiate(entry: entry, current: { self.valid }, read: read) { device, rate in
                let i = Int(device.id)
                self.writes.append("\(i):\(Int(rate))")
                self.rates[i] = rate
                try self.onWrite?(i, rate)
                return self.rates[i]!
            }
        }
    }

    @Test func prefer96ThenNoWritesForSongsAndStandby() async {
        let rig = Rig()
        #expect(await rig.run() == 96000)
        #expect(rig.writes == ["11:96000", "12:96000"])
        rig.writes.removeAll()
        for _ in 0..<10 { #expect(await rig.run(entry: false) == 96000) }
        #expect(rig.writes.isEmpty)
        rig.rates[11] = 48000
        #expect(await rig.run(entry: false) == 48000)
        #expect(rig.writes == ["12:48000"])
    }

    @Test func singleRateBluetoothOnlyChangesReceiver() async {
        let rig = Rig()
        rig.rates[11] = 48000; rig.supported[11] = [48000]
        #expect(await rig.run() == 48000)
        #expect(rig.writes == ["12:48000"])
    }

    @Test func intersectionNeverChoosesNearestOrHighRate() async {
        let rig = Rig()
        rig.rates[12] = 88200; rig.supported[12] = [88200,192000]
        #expect(await rig.run() == nil)
        #expect(rig.writes.isEmpty)
        rig.supported[12] = [44100,48000]
        #expect(await rig.run() == 48000)
        #expect(rig.writes == ["11:48000", "12:48000"])
    }

    @Test func rejected96FallsBackOnceWithBothClocksVerified() async {
        let rig = Rig()
        rig.onWrite = { [unowned rig] id, value in
            if id == 12 && value == 96000 { rig.rates[12] = 44100 }
        }
        #expect(await rig.run() == 48000)
        #expect(rig.writes == ["11:96000", "12:96000", "11:48000", "12:48000"])
        let rejected = Rig()
        rejected.onWrite = { _, _ in throw CoreAudioError.invalidPropertyData("rejected") }
        #expect(await rejected.run() == nil)
        #expect(rejected.writes == ["11:96000", "11:48000", "11:44100"])
    }

    @Test func fortyFourIsTheLastResort() async {
        let only = Rig()
        only.supported[11] = [44100]
        only.rates[12] = 48000
        #expect(await only.run() == 44100)
        #expect(only.writes == ["12:44100"])
        // A DAC that manages 48 kHz still gets it.
        let better = Rig()
        better.supported[11] = [44100,48000]
        #expect(await better.run() == 48000)
        #expect(better.writes == ["11:48000", "12:48000"])
    }

    @Test func retiredSessionAndReusedIDsCannotWriteSecondDevice() async {
        for stale in [0,11,12] {
            let rig = Rig()
            rig.onWrite = { [unowned rig] _, _ in
                if stale == 0 { rig.valid = false } else { rig.reusedID = stale }
            }
            #expect(await rig.run() == nil)
            #expect(rig.writes == ["11:96000"])
        }
    }

    @Test func cancelledTransactionDoesNotFallBack() async {
        let rig = Rig()
        rig.onWrite = { _, _ in withUnsafeCurrentTask { $0?.cancel() } }
        let task = Task { @MainActor in await rig.run() }
        let result = await task.value
        #expect(result == nil)
        #expect(rig.writes == ["11:96000"])
    }

    @Test func latePhysicalDriftRejectsGraph() async {
        let rig = Rig()
        rig.onWrite = { [unowned rig] id, _ in if id == 12 { rig.rates[11] = 44100 } }
        #expect(await rig.run() == nil)
        // A confirmed DAC clock moving while BlackHole settles is external drift,
        // not a rejected request. Never fight it by writing the fallback.
        #expect(rig.writes == ["11:96000", "12:96000"])
    }
}
