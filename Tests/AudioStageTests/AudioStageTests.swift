import Foundation
import Testing
@testable import AudioStage

@Suite("AudioStage Core Tests")
struct AudioStageTests {
    @MainActor
    @Test("SampleRateController exact match and integer-divisor fallback")
    func sampleRateSelectionExactAndFallback() {
        let supported = [44_100.0, 48_000.0, 88_200.0, 96_000.0]
        #expect(SampleRateController.selectBestSupportedSampleRate(target: 96_000.0, supported: supported) == 96_000.0)
        #expect(SampleRateController.selectBestSupportedSampleRate(target: 44_100.0, supported: supported) == 44_100.0)
        #expect(SampleRateController.selectBestSupportedSampleRate(target: 192_000.0, supported: supported) == 96_000.0)
        #expect(SampleRateController.selectBestSupportedSampleRate(target: 176_400.0, supported: supported) == 88_200.0)
    }

    @Test("BRIRLibrary canonical 22ch channel remapping")
    func brirCanonicalRemapFormats() {
        let raw4: [[Float]] = [[1], [2], [3], [4]]
        let mapped4 = BRIRLibrary.remapToCanonical22(rawChannels: raw4, format: .stereo4ch)
        #expect(mapped4.count == 22)
        #expect(mapped4[0] == [1])
        #expect(mapped4[1] == [2])
        #expect(mapped4[2] == [3])
        #expect(mapped4[3] == [4])
        #expect(mapped4[4].isEmpty)

        let raw7: [[Float]] = [[1], [2], [3], [4], [5], [6], [7]]
        let mapped7 = BRIRLibrary.remapToCanonical22(rawChannels: raw7, format: .hesuvi7ch)
        #expect(mapped7[0] == [1])
        #expect(mapped7[1] == [2])
        #expect(mapped7[2] == [2])
        #expect(mapped7[3] == [1])
        #expect(mapped7[4] == [7])
        #expect(mapped7[5] == [7])
        #expect(mapped7[6] == [3])
        #expect(mapped7[7] == [4])
        #expect(mapped7[8] == [4])
        #expect(mapped7[9] == [3])
    }

    @Test("BRIRLibrary resample preserves impulse integral within 0.05 dB")
    func brirResamplePreservesImpulseIntegral() throws {
        var impulse = [Float](repeating: 0, count: 4800)
        impulse[120] = 1.0
        let resampled = try BRIRLibrary.resampleAndTrim(
            impulse,
            from: 48_000.0,
            to: 96_000.0,
            maxFrames: 9600,
            fadeOutFrames: 200
        )
        #expect(resampled.count == 9600)
        let integral = resampled.reduce(0.0) { $0 + Double($1) }
        let errDB = abs(20.0 * log10(abs(integral)))
        #expect(errDB < 0.05)
    }

    @MainActor
    @Test("LogStreamParser detects Lossless 96 kHz and gapless Dolby Atmos transitions")
    func logStreamParserLosslessAndAtmos() {
        var parser = LogStreamParser()
        let buildLossless = "2026-12-15 20:00:01.100 Df Music subaq_buildCAAudioQueue: RP/abc123 sampleRate:96000 format:'lpcm' channelsPerFrame:2"
        let startLossless = "2026-12-15 20:00:01.150 Df Music figAudioQueueStartCommon: RP/abc123 starting active audio queue hostTimeNow:100.0 + 0.05"
        #expect(parser.consume(line: buildLossless) == nil)
        let fmt1 = parser.consume(line: startLossless)
        #expect(fmt1?.sampleRate == 96_000.0)
        #expect(fmt1?.isAtmos == false)

        let buildAtmos = "2026-12-15 20:03:00.000 Df Music subaq_buildCAAudioQueue: RP/def456 sampleRate:48000 format:'ec+3' channelsPerFrame:16"
        let startFuture = "2026-12-15 20:03:00.050 Df Music figAudioQueueStartCommon: RP/def456 starting active audio queue hostTimeNow:280.0 + 12.5"
        let renderNext = "2026-12-15 20:03:12.550 Df Music firstFrameWillRenderForItem"
        #expect(parser.consume(line: buildAtmos) == nil)
        #expect(parser.consume(line: startFuture) == nil)
        let fmt2 = parser.consume(line: renderNext)
        #expect(fmt2?.sampleRate == 48_000.0)
        #expect(fmt2?.isAtmos == true)
    }

    @MainActor
    @Test("PreferencesStore Per-Device Profile, Atmos Gain, and Output Gain round-trip")
    func deviceProfileAndOutputGainPersistence() throws {
        let store = PreferencesStore(values: MemoryTestValues())
        #expect(store.outputGainDB == 0.0)
        #expect(store.atmosGainDB == 0)
        #expect(AtmosGainPreset.allCases.map(\.decibels) == [-6.0, -4.0, -2.0, 0.0, 2.0, 4.0])
        #expect(PreferencesStore.linearGain(fromDB: 0.0) == 1.0)
        #expect(PreferencesStore.clampOutputGainDB(25.0) == 12.0)
        #expect(PreferencesStore.clampOutputGainDB(-25.0) == -12.0)
        #expect(PreferencesStore.clampAtmosGainDB(25) == 10 && PreferencesStore.clampAtmosGainDB(.nan) == 0)

        store.spatialMode = .surround6
        store.musicBRIRFilename = "Studio - Calypso.wav"
        store.atmosGainDB = 7.5
        store.outputGainDB = -1.5
        let profile = store.currentSettingsProfile(selectedPluginID: "aufx-eqmc-aiai")
        store.saveDeviceProfile(profile, for: "BuiltInHeadphoneUID")

        store.spatialMode = .off
        store.musicBRIRFilename = nil
        store.atmosGainDB = 0
        store.outputGainDB = 0.0

        let loaded = try #require(store.deviceProfile(for: "BuiltInHeadphoneUID"))
        #expect(loaded == profile)
        store.applyDeviceProfileToActivePreferences(loaded)
        #expect(store.spatialMode == .surround6)
        #expect(store.musicBRIRFilename == "Studio - Calypso.wav")
        #expect(store.atmosGainDB == 7.5)
        #expect(loaded.atmosGainRaw == "plus4", "an older version must still open the profile")
        store.applyDeviceProfileToActivePreferences({ var old = loaded; old.atmosGainRaw = "minus2"; return old }())
        #expect(store.atmosGainDB == -2, "a step chosen in an older version wins over the leftover exact value")
        #expect(store.outputGainDB == -1.5)
    }

    @Test("MIMOConvolverEngine 96 kHz UPOLS impulse unity")
    func mimoConvolverImpulseUnityAt96kHz() throws {
        var ir = [Float](repeating: 0, count: 2048)
        ir[64] = 1.0
        var speakerIRs = [[Float]](repeating: [], count: 22)
        speakerIRs[0] = ir
        speakerIRs[1] = [Float](repeating: 0, count: 2048)
        speakerIRs[2] = [Float](repeating: 0, count: 2048)
        speakerIRs[3] = ir
        var active = [Bool](repeating: false, count: 11)
        active[0] = true
        active[1] = true

        let dummyPreset = BRIRPreset(
            filename: "unit.wav",
            displayName: "Unit",
            url: URL(fileURLWithPath: "/tmp/unit.wav"),
            channelCount: 4,
            format: .stereo4ch,
            sourceSampleRate: 96_000.0,
            durationSeconds: Double(ir.count) / 96_000.0
        )
        let prepared = PreparedBRIR(
            preset: dummyPreset,
            sampleRate: 96_000.0,
            roomTail: .control,
            autoLevelApplied: false,
            appliedAutoGainDB: 0.0,
            directPeakDelaySamples: 64,
            format: .stereo4ch,
            speakerIRs: speakerIRs,
            activeSpeakers: active,
            maxIRLength: ir.count
        )

        let convolver = try #require(MIMOConvolverEngine(prepared: prepared))
        let n = 512
        var inL = [Float](repeating: 0, count: n)
        var inR = [Float](repeating: 0, count: n)
        inL[0] = 1.0
        inR[0] = -0.5
        var outL = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)

        convolver.renderStereo(
            inLeft: inL,
            inRight: inR,
            frames: n,
            modeRaw: SpatialMode.nearfield.rawIndex,
            wideEnvelopment: false,
            centerFocus: false,
            destLeft: &outL,
            destRight: &outR
        )

        #expect(abs(outL[64] - 1.0) < 1e-6)
        #expect(abs(outR[64] - (-0.5)) < 1e-6)
    }

    @Test("MIMOConvolverEngine post-120 Hz LPF LFE telemetry passes 60 Hz and rejects 1 kHz")
    func mimoConvolverFilteredLFEMeter() throws {
        var ir = [Float](repeating: 0, count: 2048)
        ir[64] = 1.0
        var speakerIRs = [[Float]](repeating: [], count: 22)
        speakerIRs[0] = ir
        speakerIRs[1] = [Float](repeating: 0, count: 2048)
        speakerIRs[2] = [Float](repeating: 0, count: 2048)
        speakerIRs[3] = ir
        var active = [Bool](repeating: false, count: 11)
        active[0] = true
        active[1] = true

        let sr = 96_000.0
        let dummyPreset = BRIRPreset(
            filename: "unit_lfe.wav",
            displayName: "UnitLFE",
            url: URL(fileURLWithPath: "/tmp/unit_lfe.wav"),
            channelCount: 4,
            format: .stereo4ch,
            sourceSampleRate: sr,
            durationSeconds: Double(ir.count) / sr
        )
        let prepared = PreparedBRIR(
            preset: dummyPreset,
            sampleRate: sr,
            roomTail: .control,
            autoLevelApplied: false,
            appliedAutoGainDB: 0.0,
            directPeakDelaySamples: 64,
            format: .stereo4ch,
            speakerIRs: speakerIRs,
            activeSpeakers: active,
            maxIRLength: ir.count
        )

        let convolver = try #require(MIMOConvolverEngine(prepared: prepared))
        let frames = 512
        let zeros = [Float](repeating: 0, count: frames)
        var outL = [Float](repeating: 0, count: frames)
        var outR = [Float](repeating: 0, count: frames)

        func runTone(freq: Double, measureLFE: Bool) -> Float {
            convolver.resetState()
            var lastRMS: Float = 0
            for block in 0..<8 {
                var lfeBuf = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let t = Double(block * frames + i) / sr
                    lfeBuf[i] = 0.5 * Float(sin(2.0 * .pi * freq * t))
                }
                convolver.renderAtmos714(
                    chL: zeros, chR: zeros, chC: zeros, chLFE: lfeBuf,
                    chLs: zeros, chRs: zeros, chLb: zeros, chRb: zeros,
                    chTfl: zeros, chTfr: zeros, chTrl: zeros, chTrr: zeros,
                    frames: frames,
                    destLeft: &outL,
                    destRight: &outR,
                    measureLFE: measureLFE
                )
                lastRMS = convolver.lastFilteredLFERMS
            }
            return lastRMS
        }

        let rmsDisabled = runTone(freq: 60.0, measureLFE: false)
        #expect(rmsDisabled == 0.0)

        let rms60Hz = runTone(freq: 60.0, measureLFE: true)
        let rms1kHz = runTone(freq: 1000.0, measureLFE: true)
        #expect(rms60Hz > 0.25)
        let rejectionDB = 20.0 * log10(Double(rms60Hz) / max(Double(rms1kHz), 1e-9))
        #expect(rejectionDB > 30.0)
    }

    @Test("MIMOConvolverEngine stereo virtual speaker metering tracks layout and Center Focus")
    func mimoConvolverStereoVirtualSpeakerMetering() throws {
        var ir = [Float](repeating: 0, count: 2048)
        ir[64] = 1.0
        var speakerIRs = [[Float]](repeating: [Float](repeating: 0, count: 2048), count: 22)
        // Activate 7.1 speakers (L, R, C, Ls, Rs, Lb, Rb -> pairs 0..6)
        for spk in 0..<7 {
            speakerIRs[spk * 2] = ir
            speakerIRs[spk * 2 + 1] = ir
        }
        var active = [Bool](repeating: false, count: 11)
        for spk in 0..<7 { active[spk] = true }

        let sr = 48_000.0
        let dummyPreset = BRIRPreset(
            filename: "unit_71.wav",
            displayName: "Unit71",
            url: URL(fileURLWithPath: "/tmp/unit_71.wav"),
            channelCount: 14,
            format: .hesuvi14ch,
            sourceSampleRate: sr,
            durationSeconds: Double(ir.count) / sr
        )
        let prepared = PreparedBRIR(
            preset: dummyPreset,
            sampleRate: sr,
            roomTail: .control,
            autoLevelApplied: false,
            appliedAutoGainDB: 0.0,
            directPeakDelaySamples: 64,
            format: .hesuvi14ch,
            speakerIRs: speakerIRs,
            activeSpeakers: active,
            maxIRLength: ir.count
        )

        let convolver = try #require(MIMOConvolverEngine(prepared: prepared))
        let frames = 512
        var inL = [Float](repeating: 0, count: frames)
        var inR = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            // Correlated + decorrelated stereo content so Mid (C) and Side (Ls/Rs/Lb/Rb) both have energy
            let t = Double(i) / sr
            let mid = 0.35 * Float(sin(2.0 * .pi * 440.0 * t))
            let side = 0.25 * Float(sin(2.0 * .pi * 660.0 * t))
            inL[i] = mid + side
            inR[i] = mid - side
        }
        var outL = [Float](repeating: 0, count: frames)
        var outR = [Float](repeating: 0, count: frames)

        // 1. measureSpeakers: false -> zeroed speaker RMS (zero idle overhead)
        convolver.renderStereo(
            inLeft: inL, inRight: inR, frames: frames,
            modeRaw: SpatialMode.surround6.rawIndex,
            wideEnvelopment: false, centerFocus: true,
            destLeft: &outL, destRight: &outR,
            measureSpeakers: false
        )
        #expect(convolver.lastStereoSpeakerRMS.0 == 0)
        #expect(convolver.lastStereoSpeakerRMS.2 == 0)

        func renderSettled(mode: SpatialMode, centerFocus: Bool) {
            convolver.resetState()
            for _ in 0..<6 {
                convolver.renderStereo(
                    inLeft: inL, inRight: inR, frames: frames,
                    modeRaw: mode.rawIndex,
                    wideEnvelopment: false, centerFocus: centerFocus,
                    destLeft: &outL, destRight: &outR,
                    measureSpeakers: true
                )
            }
        }

        // 2. Nearfield (L, R only)
        renderSettled(mode: .nearfield, centerFocus: false)
        #expect(convolver.lastStereoActiveMask == 0b0000_0011)
        #expect(convolver.lastStereoSpeakerRMS.0 > 0.1)
        #expect(convolver.lastStereoSpeakerRMS.1 > 0.1)
        #expect(convolver.lastStereoSpeakerRMS.2 == 0)

        // 3. Nearfield + Center Focus (L, R, C)
        renderSettled(mode: .nearfield, centerFocus: true)
        #expect(convolver.lastStereoActiveMask == 0b0000_0111)
        // Independent one-pole and gain-envelope reference for the sixth metered block.
        let pole = exp(-2 * Double.pi * 200 / sr)
        let smoothing = exp(-1 / (0.012 * sr))
        var low = 0.0, power = 0.0
        for i in 0..<(6 * frames) {
            let mid = Double(inL[i % frames] + inR[i % frames]) * 0.5
            low = pole * low + (1 - pole) * mid
            let gain = 0.117 * (1 - pow(smoothing, Double(i + 1)))
            let c = (mid - low) * sqrt(2.0) * gain
            if i >= 5 * frames { power += c * c }
        }
        let centerRMS = Float(sqrt(power / Double(frames)))
        #expect(abs(convolver.lastStereoSpeakerRMS.2 - centerRMS) < 0.00001)

        // 4. Surround 4.0 (L, R, Lb, Rb)
        renderSettled(mode: .surround4, centerFocus: false)
        #expect(convolver.lastStereoActiveMask == 0b0110_0011)
        #expect(convolver.lastStereoSpeakerRMS.3 == 0) // Ls inactive
        #expect(convolver.lastStereoSpeakerRMS.5 > 0.01) // Lb active

        // 5. Surround 6.0 + Center Focus (all 7 speakers)
        renderSettled(mode: .surround6, centerFocus: true)
        #expect(convolver.lastStereoActiveMask == 0b0111_1111)
        #expect(convolver.lastStereoSpeakerRMS.3 > 0.01) // Ls active
        #expect(convolver.lastStereoSpeakerRMS.4 > 0.01) // Rs active
    }

    @Test("LookaheadPeakLimiter enforces -1.0 dBFS ceiling with zero overshoot, bit-perfect bypass, and stereo linking")
    func lookaheadPeakLimiterBehavior() {
        let sr = 48_000.0
        let limiter = LookaheadPeakLimiter(sampleRate: sr)
        let delay = limiter.lookaheadFrames - 1

        // 1. Bit-perfect pass-through below -1.0 dBFS ceiling
        var minGain: Float = 1.0
        var clipped = false
        let subCeiling: Float = 0.5
        var outL: Float = 0.0
        var outR: Float = 0.0
        for i in 0..<(delay + 128) {
            let xL: Float = (i < 10) ? subCeiling : 0.0
            let xR: Float = (i < 10) ? -0.35 : 0.0
            limiter.processSample(
                inLeft: xL,
                inRight: xR,
                outLeft: &outL,
                outRight: &outR,
                minGainApplied: &minGain,
                clipped: &clipped
            )
            if i >= delay && i < delay + 10 {
                #expect(outL == subCeiling)
                #expect(outR == -0.35)
            }
        }
        #expect(minGain == 1.0)
        #expect(!clipped)

        // 2. Zero overshoot on +6 dBFS (2.0) asymmetric transient + stereo linking
        limiter.reset()
        minGain = 1.0
        clipped = false
        var maxOutL: Float = 0.0
        var maxOutR: Float = 0.0
        var linkedRatioChecked = false
        for i in 0..<(delay + 4096) {
            // Left channel gets +6 dBFS step for 256 samples; Right channel gets 0.5
            let inL: Float = (i >= 64 && i < 320) ? 2.0 : 0.0
            let inR: Float = (i >= 64 && i < 320) ? 0.5 : 0.0
            limiter.processSample(
                inLeft: inL,
                inRight: inR,
                outLeft: &outL,
                outRight: &outR,
                minGainApplied: &minGain,
                clipped: &clipped
            )
            maxOutL = max(maxOutL, abs(outL))
            maxOutR = max(maxOutR, abs(outR))
            if i == 64 + delay + 128 {
                // Inside steady limiting, stereo-linked gain keeps L/R ratio exactly 4:1
                #expect(abs((outL / max(outR, 1e-6)) - 4.0) < 1e-3)
                linkedRatioChecked = true
            }
        }
        #expect(linkedRatioChecked)
        #expect(!clipped)
        #expect(maxOutL <= LookaheadPeakLimiter.defaultCeilingLinear + 1e-4)
        #expect(minGain < 0.5)

        // 3. Recovery back to unity (1.0) after silence (1.0 s > 5.5x slow release tau)
        var recoveryMinGain: Float = 1.0
        for _ in 0..<48_000 { // 1000 ms silence
            limiter.processSample(
                inLeft: 0.0,
                inRight: 0.0,
                outLeft: &outL,
                outRight: &outR,
                minGainApplied: &recoveryMinGain,
                clipped: &clipped
            )
        }
        var postRecoveryMinGain: Float = 1.0
        limiter.processSample(
            inLeft: 0.25,
            inRight: 0.25,
            outLeft: &outL,
            outRight: &outR,
            minGainApplied: &postRecoveryMinGain,
            clipped: &clipped
        )
        #expect(postRecoveryMinGain == 1.0)
    }

    @Test("BRIRLibrary.calibrateCenterChannel symmetrizes direct sound, flips inverted polarity, and preserves late reverb")
    func brirCenterChannelCalibration() {
        let sr = 48_000.0
        let n = 2048
        let peakIdx = 120

        // Symmetric Front L/R direct impulses at `peakIdx`
        var flToL = [Float](repeating: 0, count: n)
        var flToR = [Float](repeating: 0, count: n)
        var frToL = [Float](repeating: 0, count: n)
        var frToR = [Float](repeating: 0, count: n)
        flToL[peakIdx] = 1.0
        frToR[peakIdx] = 1.0
        flToR[peakIdx + 12] = 0.4
        frToL[peakIdx + 12] = 0.4

        // Asymmetric + inverted polarity Center impulse (-5 samples ITD on L, +1.5 dB ILD on L) + decorrelated late reverb (>20 ms)
        var cToL = [Float](repeating: 0, count: n)
        var cToR = [Float](repeating: 0, count: n)
        cToL[peakIdx - 5] = -1.19
        cToR[peakIdx] = -1.00
        // Late reverb spikes at 25 ms (sample 1200) — intentionally asymmetric to verify preservation
        cToL[peakIdx + 1200] = 0.15
        cToR[peakIdx + 1200] = -0.12

        let (calL, calR) = BRIRLibrary.calibrateCenterChannel(
            flToL: flToL,
            flToR: flToR,
            frToL: frToL,
            frToR: frToR,
            cToL: cToL,
            cToR: cToR,
            sampleRate: sr
        )

        // 1. Direct sound (0..10 ms around peak) must be symmetric (< 0.01 residual from late-tail FFT sinc) and positive-polarity aligned with FL+FR
        let directEnd = min(n, peakIdx + Int(0.010 * sr))
        var maxDirectDiff: Float = 0.0
        var directMaxL: Float = -Float.greatestFiniteMagnitude
        for i in 0..<directEnd {
            maxDirectDiff = max(maxDirectDiff, abs(calL[i] - calR[i]))
            if calL[i] > directMaxL { directMaxL = calL[i] }
        }
        #expect(maxDirectDiff < 0.01)
        #expect(directMaxL > 0.8)

        // 2. Late reverb (>20 ms) must preserve distinct L/R stereo decorrelation
        let lateStart = peakIdx + Int(0.020 * sr)
        var maxLateDiff: Float = 0.0
        for i in lateStart..<n {
            maxLateDiff = max(maxLateDiff, abs(calL[i] - calR[i]))
        }
        #expect(maxLateDiff > 0.10)
    }

    @Test("MIMOConvolverEngine gentle Center Focus uses the quarter-strength speaker ratio")
    func mimoConvolverQuarterCenterFocus() throws {
        var ir = [Float](repeating: 0, count: 2048)
        ir[64] = 1.0
        var speakerIRs = [[Float]](repeating: [Float](repeating: 0, count: 2048), count: 22)
        // Unity L->L, R->R, and C->L/R
        speakerIRs[0] = ir
        speakerIRs[3] = ir
        speakerIRs[4] = ir
        speakerIRs[5] = ir
        var active = [Bool](repeating: false, count: 11)
        active[0] = true; active[1] = true; active[2] = true

        let sr = 48_000.0
        let dummyPreset = BRIRPreset(
            filename: "unit_cf.wav",
            displayName: "UnitCF",
            url: URL(fileURLWithPath: "/tmp/unit_cf.wav"),
            channelCount: 14,
            format: .hesuvi14ch,
            sourceSampleRate: sr,
            durationSeconds: Double(ir.count) / sr
        )
        let prepared = PreparedBRIR(
            preset: dummyPreset,
            sampleRate: sr,
            roomTail: .control,
            autoLevelApplied: false,
            appliedAutoGainDB: 0.0,
            directPeakDelaySamples: 64,
            format: .hesuvi14ch,
            speakerIRs: speakerIRs,
            activeSpeakers: active,
            maxIRLength: ir.count
        )

        let convolver = try #require(MIMOConvolverEngine(prepared: prepared))
        let frames = 512
        var mono = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            // 4 kHz tone well above the 200 Hz bass-locked crossover
            mono[i] = 0.4 * Float(sin(2.0 * .pi * 4000.0 * Double(i) / sr))
        }
        var outL = [Float](repeating: 0, count: frames)
        var outR = [Float](repeating: 0, count: frames)

        for _ in 0..<12 {
            convolver.renderStereo(
                inLeft: mono, inRight: mono, frames: frames,
                modeRaw: SpatialMode.nearfield.rawIndex,
                wideEnvelopment: false, centerFocus: true,
                destLeft: &outL, destRight: &outR,
                measureSpeakers: true
            )
        }
        let sp = convolver.lastStereoSpeakerRMS
        // The high-pass branch keeps the existing √2 compensation for the center speaker.
        let expectedRatio: Float = (0.117 * 1.41421356) / 0.945
        let ratio = sp.2 / max(sp.0, 1e-6)
        #expect(abs(ratio - expectedRatio) < 0.005)
    }
}
