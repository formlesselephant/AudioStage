import AVFAudio
import CoreAudio
import Darwin
import Foundation
import Testing
@testable import AudioStage

@Suite("Offline safety regressions")
struct SafetyTests {
    @Test func personalImportNeverReplacesAnExistingFile() throws {
        try IsolatedFixture.withDirectory { root in
            let fm = FileManager.default
            let libraryDirectory = root.appendingPathComponent("Library", isDirectory: true)
            let library = BRIRLibrary(directoryURL: libraryDirectory)
            library.ensureDirectoryExists()
            let source = root.appendingPathComponent("Fixture.wav")
            let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_Quadraphonic))
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channelLayout: layout)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64))
            buffer.frameLength = 64
            for channel in 0..<4 { buffer.floatChannelData![channel].update(repeating: 0.1, count: 64) }
            do {
                var settings = format.settings
                settings[AVLinearPCMIsNonInterleaved] = false
                let file = try AVAudioFile(forWriting: source, settings: settings)
                try file.write(from: buffer)
            }
            let original = try Data(contentsOf: source)
            let destination = libraryDirectory
                .appendingPathComponent(BRIRLibrary.personalSubdirectoryName, isDirectory: true)
                .appendingPathComponent(source.lastPathComponent)
            let imported = try library.importBRIR(from: source)
            try #require(imported.url == destination)
            #expect(try Data(contentsOf: destination) == original)
            #expect(try library.importBRIR(from: destination).url == destination)
            // A virtual room is scanned first and found again by its saved name, apart from imports.
            try fm.copyItem(at: source, to: library.virtualDirectoryURL.appendingPathComponent("Cinema - Ideal.wav"))
            try fm.copyItem(at: source, to: library.virtualDirectoryURL.appendingPathComponent("Studio - Ideal.wav"))
            try fm.copyItem(at: source, to: library.virtualDirectoryURL.appendingPathComponent("Reference - Ideal.wav"))
            let scanned = library.scanPresets()
            #expect(scanned.map(\.filename) == ["Virtual/Studio - Ideal.wav", "Virtual/Reference - Ideal.wav", "Virtual/Cinema - Ideal.wav",
                                                "Personal/Fixture.wav"])
            #expect(library.preset(forFilename: "Virtual/Studio - Ideal.wav")?.category == .virtual)
            try fm.removeItem(at: library.virtualDirectoryURL)
            let previous = Data("must survive".utf8)
            try previous.write(to: destination)
            #expect(throws: (any Error).self) { try library.importBRIR(from: source) }
            #expect(try Data(contentsOf: destination) == previous)
            try fm.removeItem(at: destination)
            try fm.createSymbolicLink(at: destination, withDestinationURL: source)
            // The fixture cleanup rejects symlinks. Unlink only this entry, without following it.
            defer { #expect(unlink(destination.path) == 0) }
            #expect(throws: (any Error).self) { try library.importBRIR(from: source) }
            #expect(try fm.destinationOfSymbolicLink(atPath: destination.path) == source.path)
            #expect(try Data(contentsOf: source) == original)
        }
    }

    private final class FakeOutput: OutputControlIO {
        var identity = "dac"
        var volume: [UInt32: Float] = [:]
        var muted: Float?
        var denied: UInt32?
        var failRead = false
        var ignoreWrites = false
        var quantize: ((Float) -> Float)?
        var writes = 0
        var controls: OutputControls { OutputControls(id: 1, uid: "dac", io: self) }
        func uid(_ device: AudioDeviceID) -> String? { identity }
        func has(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            control == .volume ? volume[element] != nil : (element == 0 && muted != nil)
        }
        func writable(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool { denied != element }
        func read(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Float? {
            if failRead { return nil }
            return control == .volume ? volume[element] : muted
        }
        func write(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32, _ value: Float) -> Bool {
            guard denied != element else { return false }
            writes += 1
            if !ignoreWrites {
                if control == .volume { volume[element] = quantize?(value) ?? value } else { muted = value }
            }
            return true
        }
    }

    @Test(arguments: [Float(0), 0.05, 0.20, 0.42, 0.70, 1])
    func firstTakeoverNeverRaisesVolume(_ old: Float) {
        let dac = FakeOutput()
        dac.volume = [0: old]
        dac.muted = 1
        #expect(dac.controls.apply(.volume, 0.42, ceilingOnly: true))
        #expect(dac.volume[0] == min(old, 0.42))
        #expect(dac.writes == (old > 0.42 ? 1 : 0))
        #expect(dac.muted == 1)
    }

    @MainActor @Test func unverifiedOrDisabledTakeoverIsNotCommitted() {
        // Preserve the original stricter 42% regression as a non-default policy.
        let store = PreferencesStore(values: MemoryTestValues(), initializationCeiling: 0.42)
        let dac = FakeOutput()
        dac.volume = [1: 0.1, 2: 1]
        store.checkFirstTakeover(dac.controls)
        store.setDeviceEnabled(true, for: "dac")
        dac.identity = "reused"
        store.checkFirstTakeover(dac.controls)
        dac.identity = "dac"
        dac.failRead = true
        store.checkFirstTakeover(dac.controls)
        dac.failRead = false
        dac.denied = 2
        store.checkFirstTakeover(dac.controls)
        #expect(dac.writes == 0)
        dac.denied = nil
        dac.ignoreWrites = true
        store.checkFirstTakeover(dac.controls)
        #expect(!store.isDeviceKnown("dac"))
        dac.ignoreWrites = false
        store.checkFirstTakeover(dac.controls)
        #expect(store.isDeviceKnown("dac"))
        #expect(dac.volume == [1: 0.1, 2: 0.42])
        dac.volume[2] = 0.8
        store.checkFirstTakeover(dac.controls)
        #expect(dac.volume[2] == 0.8)
    }

    @MainActor @Test func knownHeadphonesReattachedWhileIdle() {
        let store = PreferencesStore(values: MemoryTestValues())
        store.setDeviceEnabled(true, for: "dac")
        store.markDeviceKnown("dac")
        let dac = FakeOutput()
        dac.volume = [0: 1]
        dac.muted = 1
        store.checkFirstTakeover(dac.controls)
        #expect(dac.volume[0] == 0.66)
        #expect(dac.muted == 1)
    }

    @MainActor @Test func firstSignalCatchesDelayedRestoreButSameSessionHonorsLaterRequests() {
        let store = PreferencesStore(values: MemoryTestValues())
        let dac = FakeOutput()
        store.setDeviceEnabled(true, for: "dac")
        dac.volume = [0: 0.625]
        #expect(store.checkFirstTakeover(dac.controls))
        #expect(dac.writes == 0)
        let ticket = store.volumeSession
        dac.volume[0] = 1
        dac.ignoreWrites = true
        #expect(!store.verifyVolume(dac.controls, session: ticket))
        dac.ignoreWrites = false
        #expect(store.verifyVolume(dac.controls, session: ticket))
        #expect(dac.volume[0] == 0.66)
        store.finishVolumeSessionCheck(ticket)
        dac.volume[0] = 0.8
        #expect(store.checkFirstTakeover(dac.controls))
        #expect(dac.volume[0] == 0.8)
        store.endVolumeSession()
        #expect(store.checkFirstTakeover(dac.controls))
        #expect(dac.volume[0] == 0.66)
        store.finishVolumeSessionCheck(ticket)
        #expect(store.needsFirstSignalCheck)
        #expect(!store.verifyVolume(dac.controls, session: ticket))
    }

    @Test func quantizationNeedsRealAttenuation() {
        let dac = FakeOutput()
        dac.volume = [1: 0.125, 2: 1]
        dac.quantize = { _ in 0.671875 }
        #expect(dac.controls.apply(.volume, 0.66, ceilingOnly: true))
        #expect(dac.volume == [1: 0.125, 2: 0.671875])
        dac.ignoreWrites = true
        #expect(!dac.controls.apply(.volume, 0.66, ceilingOnly: true))
        dac.ignoreWrites = false
        dac.quantize = { _ in 0.69 }
        dac.volume[2] = 1
        #expect(!dac.controls.apply(.volume, 0.66, ceilingOnly: true))
    }

    @Test(arguments: [Float(0), 0.05, 0.20, 0.42, 0.625, 0.66, 0.67, 0.70, 1])
    func connectionCeiling(_ old: Float) {
        let dac = FakeOutput()
        dac.volume = [0: old]
        dac.muted = 1
        #expect(dac.controls.protect(ceiling: 0.66, previous: [:]) == [0: min(0.66, old)])
        #expect(dac.writes == (old > 0.66 ? 1 : 0))
        #expect(dac.muted == 1)
    }

    @Test func simulatedHardwareSteps() throws {
        for steps: Float in [64, 128] {
            for rule: FloatingPointRoundingRule in [.up, .down] {
                for exponent: Float in [1, 2] {
                    let dac = FakeOutput()
                    dac.volume = [0: 1]
                    dac.quantize = { pow((pow($0, exponent) * steps).rounded(rule) / steps, 1 / exponent) }
                    let result = try #require(dac.controls.protect(ceiling: 0.66, previous: [:]))
                    #expect(result[0]! <= 0.68)
                    #expect(dac.controls.protect(ceiling: 0.66, previous: result) == result)
                    #expect(dac.writes == 1)
                }
            }
        }
    }

    @Test func staleVirtualFullScaleIsNotAUserRequest() {
        let dac = FakeOutput(), virtual = FakeOutput()
        dac.volume = [0: 0.625]; dac.muted = 1
        virtual.volume = [0: 1]; virtual.muted = 0
        var mirror = VolumeMirror()
        let seeded = mirror.seed(from: dac.controls, to: virtual.controls)
        #expect(seeded)
        virtual.volume[0] = 1; virtual.muted = 0
        mirror.changed(.volume, from: virtual.controls, to: dac.controls, protecting: true)
        mirror.changed(.mute, from: virtual.controls, to: dac.controls, protecting: true)
        #expect(dac.writes == 0)
        virtual.volume[0] = 0.2
        mirror.changed(.volume, from: virtual.controls, to: dac.controls, protecting: true)
        #expect(dac.volume[0] == 0.2)
        virtual.volume[0] = 0.8
        mirror.changed(.volume, from: virtual.controls, to: dac.controls)
        #expect(dac.volume[0] == 0.8)
        #expect(dac.muted == 1)
    }

    @MainActor @Test func fixedDACConsentDoesNotSurviveReconnection() {
        let store = PreferencesStore(values: MemoryTestValues())
        let dac = FakeOutput()
        store.setDeviceEnabled(true, for: "dac")
        #expect(!store.checkFirstTakeover(dac.controls))
        dac.denied = 0; dac.volume[0] = 0.5
        #expect(!store.checkFirstTakeover(dac.controls))
        let old = store.volumeSession
        store.finishVolumeSessionCheck(old, explicitlyAllowed: true)
        #expect(!store.needsFirstSignalCheck)
        store.endVolumeSession()
        #expect(!store.checkFirstTakeover(dac.controls))
        store.finishVolumeSessionCheck(old, explicitlyAllowed: true)
        #expect(store.needsFirstSignalCheck)
        #expect(!store.isDeviceKnown("dac"))
        #expect(dac.writes == 0)
    }

    @Test(arguments: [16, 32, 64, 100, 128])
    func mirrorReturnsToSeedAfterQuantization(_ steps: Int) throws {
        let dac = FakeOutput(), slider = FakeOutput()
        dac.volume = [0: 0.25]; slider.volume = [0: 1]
        dac.quantize = { ($0 * Float(steps)).rounded() / Float(steps) }
        var mirror = VolumeMirror()
        let seeded = mirror.seed(from: dac.controls, to: slider.controls)
        #expect(seeded)
        slider.volume[0] = 0.66
        mirror.changed(.volume, from: slider.controls, to: dac.controls)
        #expect(try #require(dac.volume[0]) > 0.6)
        slider.volume[0] = 0.25
        mirror.changed(.volume, from: slider.controls, to: dac.controls)
        #expect(dac.volume[0] == 0.25)
        #expect(dac.writes == 2)
    }

    @Test func mirrorRecoversAfterFailedReadbackWithoutRaisingOtherChannel() {
        let dac = FakeOutput(), slider = FakeOutput()
        dac.volume = [1: 0.25, 2: 0.25]; slider.volume = [0: 0]
        var mirror = VolumeMirror()
        let seeded = mirror.seed(from: dac.controls, to: slider.controls)
        #expect(seeded)
        dac.quantize = { [weak dac] value in dac?.failRead = true; return value }
        slider.volume[0] = 0.8
        mirror.changed(.volume, from: slider.controls, to: dac.controls)
        #expect(dac.volume[1] == 0.8)
        dac.quantize = nil; dac.failRead = false; dac.volume[2] = 0.1
        slider.volume[0] = 0.25
        mirror.changed(.volume, from: slider.controls, to: dac.controls)
        #expect(dac.volume == [1: 0.25, 2: 0.1])
    }

    @Test func mirrorRetriesPartialStereoAttenuation() {
        let dac = FakeOutput(), slider = FakeOutput()
        dac.volume = [1: 0.25, 2: 0.25]; slider.volume = [0: 0]
        var mirror = VolumeMirror()
        let seeded = mirror.seed(from: dac.controls, to: slider.controls)
        #expect(seeded)
        dac.denied = 2
        slider.volume[0] = 0.8
        mirror.changed(.volume, from: slider.controls, to: dac.controls)
        slider.volume[0] = 0.25
        mirror.changed(.volume, from: slider.controls, to: dac.controls)
        #expect(dac.volume == [1: 0.25, 2: 0.25])
    }

    @Test func mirrorOnlyPropagatesVerifiedChanges() {
        let dac = FakeOutput(), virtual = FakeOutput()
        dac.muted = 1
        virtual.muted = 0
        virtual.volume = [0: 1]
        var mirror = VolumeMirror()
        mirror.seed(from: dac.controls, to: virtual.controls)
        #expect(virtual.muted == 1)
        virtual.muted = 0
        virtual.failRead = true
        mirror.changed(.mute, from: virtual.controls, to: dac.controls)
        #expect(dac.muted == 1)
        virtual.failRead = false
        mirror.changed(.mute, from: virtual.controls, to: dac.controls)
        #expect(dac.muted == 0) // fixed volume, independent mute
        dac.volume = [0: 0.2]
        dac.muted = 1
        mirror.changed(.volume, from: virtual.controls, to: dac.controls)
        #expect(dac.volume[0] == 0.2) // stale seed
        virtual.volume[0] = 0.6
        dac.identity = "different"
        mirror.changed(.volume, from: virtual.controls, to: dac.controls)
        #expect(dac.volume[0] == 0.2)
        dac.identity = "dac"
        mirror.changed(.volume, from: virtual.controls, to: dac.controls)
        #expect(dac.volume[0] == 0.6)
        #expect(dac.muted == 1)
    }

    @MainActor @Test func pluginHostEligibilityDoesNotRequireAPreviousSelection() {
        let device = OutputDeviceInfo(id: 1, uid: "fake", name: "fake", sampleRate: 96000, availableSampleRates: [])
        #expect(AppController.canHostPlugin(state: .running(device), sleeping: false, windowVisible: false))
        #expect(!AppController.canHostPlugin(state: .standby(device), sleeping: false, windowVisible: false))
        #expect(!AppController.canHostPlugin(state: .running(device), sleeping: true, windowVisible: true))
        #expect(AppController.canHostPlugin(state: .idle, sleeping: false, windowVisible: true))
    }

    @Test func offlineRenderInstallsAndRemovesAU() {
        let renderer = RealtimeRenderEngine()
        renderer.setSampleRate(48000)
        renderer.isActive = true
        let input = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let output = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { input.deallocate(); output.deallocate() }
        input.initialize(repeating: 0.25, count: 512)
        var source = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: input))
        var dest = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: output))
        var time = AudioTimeStamp()
        func settled() -> Float {
            for _ in 0..<30 { _ = renderer.processIO(inNow: &time, inInputData: &source, outOutputData: &dest) }
            return output[511]
        }
        #expect(settled() == 0.25)
        renderer.setAURenderBlock { flags, timestamp, frames, bus, data, pull in
            guard let pull else { return -1 }
            let status = pull(flags, timestamp, frames, bus, data)
            for buffer in UnsafeMutableAudioBufferListPointer(data) {
                guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { return -1 }
                for i in 0..<Int(frames) { samples[i] *= 0.5 }
            }
            return status
        }
        #expect(settled() == 0.125)
        renderer.setAURenderBlock(nil)
        #expect(settled() == 0.25)
    }

    @MainActor @Test func firstEnableDoesNotSeedItselfAsKnown() {
        let store = PreferencesStore(values: MemoryTestValues())
        store.setDeviceEnabled(true, for: "first")
        #expect(!store.isDeviceKnown("first"))
        store.markDeviceKnown("first")
        #expect(store.isDeviceKnown("first"))
    }
}
