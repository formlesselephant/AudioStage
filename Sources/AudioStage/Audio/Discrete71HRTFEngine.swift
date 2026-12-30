import AudioToolbox
import Foundation

/// Real-time safe discrete 5.1 / 7.1 / 7.1.4 Atmos surround-to-binaural renderer:
/// - Ch 1–2 (L, R): 0.000 dB flat BS2B Nearfield Front (700 Hz, 6.0 dB low-frequency feed)
/// - Ch 3 (C): Pure flat phantom center (-3.01 dB equal ear sum -> 0.00 dB dialog coloration)
/// - Ch 4 (LFE): 120 Hz 2nd-order Butterworth LPF summed equally to L/R (never passed through HRTF)
/// - Ch 5–8 (Ls/Rs @ ±105°, Rls/Rrs @ ±145°, 0° elevation) & Ch 9–12 (Vhl/Vhr @ ±45°, Ltr/Rtr @ ±135°, +45° elevation):
///     8 independent mono buses rendered via Apple `AUSpatialMixer` (`HRTFHQ`, +3.0 dB ITU power calibration)
/// - Master gain: unity internal output (`1.0`); user-adjustable Atmos Gain (-3..+8 dB) is applied smoothly in `RealtimeRenderEngine`.
///
/// Strictly zero heap allocations, zero locks, zero ObjC dispatch, and zero logging inside `render`.
final class Discrete71HRTFEngine: @unchecked Sendable {
    private static let busCount = 8
    private static let azimuths: [Float] = [
        -105.0, 105.0,   // Ls, Rs
        -145.0, 145.0,   // Rls, Rrs
        -45.0,  45.0,    // Vhl, Vhr (Top Front)
        -135.0, 135.0    // Ltr, Rtr (Top Rear)
    ]
    private static let elevations: [Float] = [
        0.0, 0.0,
        0.0, 0.0,
        45.0, 45.0,
        45.0, 45.0
    ]

    private static let crossfeedCutoffHz: Double = 700.0
    private static let crossfeedLowGain: Float = 0.3339
    private static let centerScale: Float = 0.70710678
    let maxFrames: Int
    private var audioUnit: AudioUnit?
    private var mixerReady = true
    private var sampleRate: Double

    private let busLs: UnsafeMutablePointer<Float>
    private let busRs: UnsafeMutablePointer<Float>
    private let busLb: UnsafeMutablePointer<Float>
    private let busRb: UnsafeMutablePointer<Float>
    private let busTfl: UnsafeMutablePointer<Float>
    private let busTfr: UnsafeMutablePointer<Float>
    private let busTrl: UnsafeMutablePointer<Float>
    private let busTrr: UnsafeMutablePointer<Float>
    private let hrtfOutL: UnsafeMutablePointer<Float>
    private let hrtfOutR: UnsafeMutablePointer<Float>
    private let outputABL: UnsafeMutableAudioBufferListPointer

    private var currentFrames: Int = 0
    private var sampleTimeCounter: Double = 0

    // BS2B single-pole low-pass state for Front L/R
    private var bs2bAlpha: Float = 0.0
    private var bs2bLPState: Float = 0.0

    // 120 Hz 2nd-order Butterworth LPF (Direct Form II Transposed) for LFE
    private var lfeB0: Float = 0.0
    private var lfeB1: Float = 0.0
    private var lfeB2: Float = 0.0
    private var lfeA1: Float = 0.0
    private var lfeA2: Float = 0.0
    private var lfeZ1: Float = 0.0
    private var lfeZ2: Float = 0.0
    private var lfeGain: Float = LFEChannel.fallbackGain
    /// One gain on the whole output, so Built-in plays at the level of an auto-levelled room.
    private(set) var outputTrim: Float = 1.0
    private(set) var lastFilteredLFERMS: Float = 0.0

    init(sampleRate: Double, maxFrames: Int = RealtimeRenderEngine.maxFrames) throws {
        self.maxFrames = maxFrames
        self.sampleRate = max(8_000.0, sampleRate)

        busLs = .allocate(capacity: maxFrames); busLs.initialize(repeating: 0, count: maxFrames)
        busRs = .allocate(capacity: maxFrames); busRs.initialize(repeating: 0, count: maxFrames)
        busLb = .allocate(capacity: maxFrames); busLb.initialize(repeating: 0, count: maxFrames)
        busRb = .allocate(capacity: maxFrames); busRb.initialize(repeating: 0, count: maxFrames)
        busTfl = .allocate(capacity: maxFrames); busTfl.initialize(repeating: 0, count: maxFrames)
        busTfr = .allocate(capacity: maxFrames); busTfr.initialize(repeating: 0, count: maxFrames)
        busTrl = .allocate(capacity: maxFrames); busTrl.initialize(repeating: 0, count: maxFrames)
        busTrr = .allocate(capacity: maxFrames); busTrr.initialize(repeating: 0, count: maxFrames)
        hrtfOutL = .allocate(capacity: maxFrames); hrtfOutL.initialize(repeating: 0, count: maxFrames)
        hrtfOutR = .allocate(capacity: maxFrames); hrtfOutR.initialize(repeating: 0, count: maxFrames)

        outputABL = AudioBufferList.allocate(maximumBuffers: 2)
        outputABL[0] = AudioBuffer(
            mNumberChannels: 1,
            mDataByteSize: UInt32(maxFrames * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(hrtfOutL)
        )
        outputABL[1] = AudioBuffer(
            mNumberChannels: 1,
            mDataByteSize: UInt32(maxFrames * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(hrtfOutR)
        )

        configureFilters(sampleRate: self.sampleRate)
        try createAndInitializeMixer(sampleRate: self.sampleRate)
    }

    deinit {
        disposeMixer()
        outputABL.unsafeMutablePointer.deallocate()

        for ptr in [busLs, busRs, busLb, busRb, busTfl, busTfr, busTrl, busTrr, hrtfOutL, hrtfOutR] {
            ptr.deinitialize(count: maxFrames)
            ptr.deallocate()
        }
    }

    /// Reconfigures filters and `AUSpatialMixer` in-place for a new sample rate (must be called while IOProc is stopped).
    func updateSampleRate(_ newSampleRate: Double) throws {
        let sr = max(8_000.0, newSampleRate)
        sampleRate = sr
        configureFilters(sampleRate: sr)
        resetState()

        guard let unit = audioUnit else {
            try createAndInitializeMixer(sampleRate: sr)
            return
        }

        _ = AudioUnitUninitialize(unit)
        try applyFormatsAndParameters(to: unit, sampleRate: sr)
        let initStatus = AudioUnitInitialize(unit)
        guard initStatus == noErr else {
            throw CoreAudioError.osStatus(initStatus, "Discrete714 AudioUnitInitialize")
        }
        applySpatialParameters(to: unit)
        mixerReady = true
    }

    /// Control plane only, while stopped or with the Wet chain parked.
    func resetState() {
        bs2bLPState = 0.0
        lfeZ1 = 0.0
        lfeZ2 = 0.0
        lastFilteredLFERMS = 0.0
        sampleTimeCounter = 0.0
        if let unit = audioUnit {
            mixerReady = AudioUnitReset(unit, kAudioUnitScope_Global, 0) == noErr
        }
    }

    /// Real-time 12-channel discrete Atmos 7.1.4 rendering entry point (zero allocations, zero locks).
    private(set) var usingBedFallback = false

    func render(
        chL: UnsafePointer<Float>,
        chR: UnsafePointer<Float>,
        chC: UnsafePointer<Float>,
        chLFE: UnsafePointer<Float>,
        chLs: UnsafePointer<Float>,
        chRs: UnsafePointer<Float>,
        chLb: UnsafePointer<Float>,
        chRb: UnsafePointer<Float>,
        chTfl: UnsafePointer<Float>,
        chTfr: UnsafePointer<Float>,
        chTrl: UnsafePointer<Float>,
        chTrr: UnsafePointer<Float>,
        frames: Int,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>,
        measureLFE: Bool = false
    ) {
        let count = min(frames, maxFrames)
        guard count > 0 else { return }
        currentFrames = count

        busLs.update(from: chLs, count: count)
        busRs.update(from: chRs, count: count)
        busLb.update(from: chLb, count: count)
        busRb.update(from: chRb, count: count)
        busTfl.update(from: chTfl, count: count)
        busTfr.update(from: chTfr, count: count)
        busTrl.update(from: chTrl, count: count)
        busTrr.update(from: chTrr, count: count)

        let alpha = bs2bAlpha
        let oneMinusAlpha = 1.0 - alpha
        let bs2bFeed = Self.crossfeedLowGain
        let cScale = Self.centerScale
        let lfeGain = self.lfeGain
        let b0 = lfeB0, b1 = lfeB1, b2 = lfeB2, a1 = lfeA1, a2 = lfeA2

        var lp = bs2bLPState
        var z1 = lfeZ1
        var z2 = lfeZ2

        var lfeSq: Float = 0.0
        for frame in 0..<count {
            let l = chL[frame]
            let r = chR[frame]
            let c = chC[frame]
            let lfe = chLFE[frame]

            lp = oneMinusAlpha * (l - r) + alpha * lp
            let delta = lp * bs2bFeed
            let fl = l - delta
            let fr = r + delta

            let lfeFiltered = b0 * lfe + z1
            z1 = b1 * lfe - a1 * lfeFiltered + z2
            z2 = b2 * lfe - a2 * lfeFiltered
            if measureLFE {
                lfeSq += lfeFiltered * lfeFiltered
            }

            let monoAdd = c * cScale + lfeFiltered * lfeGain
            destLeft[frame] = fl + monoAdd
            destRight[frame] = fr + monoAdd
        }
        if measureLFE {
            lastFilteredLFERMS = sqrtf(lfeSq / Float(count))
        }

        bs2bLPState = (abs(lp) >= 1e-20) ? lp : 0.0
        lfeZ1 = (abs(z1) >= 1e-20) ? z1 : 0.0
        lfeZ2 = (abs(z2) >= 1e-20) ? z2 : 0.0

        var hrtfValid = false
        if mixerReady, let unit = audioUnit {
            let byteSize = UInt32(count * MemoryLayout<Float>.size)
            outputABL.unsafeMutablePointer.pointee.mNumberBuffers = 2
            outputABL[0] = AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: byteSize,
                mData: UnsafeMutableRawPointer(hrtfOutL)
            )
            outputABL[1] = AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: byteSize,
                mData: UnsafeMutableRawPointer(hrtfOutR)
            )

            var actionFlags = AudioUnitRenderActionFlags()
            var timestamp = AudioTimeStamp()
            timestamp.mSampleTime = sampleTimeCounter
            timestamp.mFlags = .sampleTimeValid

            hrtfOutL.update(repeating: 0, count: count)
            hrtfOutR.update(repeating: 0, count: count)
            let status = AudioUnitRender(
                unit,
                &actionFlags,
                &timestamp,
                0,
                UInt32(count),
                outputABL.unsafeMutablePointer
            )
            hrtfValid = status == noErr && AUOutputSafety.valid(outputABL, hrtfOutL, hrtfOutR, bytes: byteSize)
            if hrtfValid {
                for i in 0..<count where !hrtfOutL[i].isFinite || !hrtfOutR[i].isFinite {
                    hrtfValid = false
                    break
                }
            }
        }
        sampleTimeCounter += Double(count)

        usingBedFallback = !hrtfValid
        if hrtfValid {
            for frame in 0..<count {
                destLeft[frame] += hrtfOutL[frame]
                destRight[frame] += hrtfOutR[frame]
            }
        } else {
            // Front, centre and filtered LFE were already rendered above. Fold only
            // the missing buses, with the same coefficients as the Dry reference.
            for i in 0..<count {
                destLeft[i] += (chLs[i] + chLb[i]) * Self.centerScale + (chTfl[i] + chTrl[i]) * 0.5
                destRight[i] += (chRs[i] + chRb[i]) * Self.centerScale + (chTfr[i] + chTrr[i]) * 0.5
            }
        }

        let trim = outputTrim
        for i in 0..<count {
            destLeft[i] *= trim
            destRight[i] *= trim
        }
    }

    // MARK: - Private Setup

    private func configureFilters(sampleRate sr: Double) {
        bs2bAlpha = Float(exp(-2.0 * .pi * Self.crossfeedCutoffHz / sr))

        let lowPass = LFEChannel.LowPass(sampleRate: sr)
        lfeB0 = Float(lowPass.b0)
        lfeB1 = Float(lowPass.b1)
        lfeB2 = Float(lowPass.b2)
        lfeA1 = Float(lowPass.a1)
        lfeA2 = Float(lowPass.a2)
        // The centre reaches each ear flat at `centerScale`; the LFE sits 10 dB above it in band.
        let center = Double(Self.centerScale)
        lfeGain = LFEChannel.magnitude(referencePower: center * center, sampleRate: sr).map(Float.init)
            ?? LFEChannel.fallbackGain
        outputTrim = Self.roomLevelTrim(crossfeedAlpha: bs2bAlpha, sampleRate: sr)
    }

    /// The rooms' auto-level measure and target, applied to the crossfed front pair.
    private static func roomLevelTrim(crossfeedAlpha alpha: Float, sampleRate: Double) -> Float {
        var direct = [Float](repeating: 0, count: 8192)
        var cross = direct
        var state: Float = 1.0 - alpha
        for i in cross.indices {
            cross[i] = state * crossfeedLowGain
            direct[i] = -cross[i]
            state *= alpha
        }
        direct[0] += 1.0
        return BRIRLibrary.computeFrontBroadbandAutoLevelGain(
            flToL: direct, flToR: cross, frToL: cross, frToR: direct, sampleRate: sampleRate)
    }

    private func createAndInitializeMixer(sampleRate sr: Double) throws {
        disposeMixer()

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Mixer,
            componentSubType: kAudioUnitSubType_SpatialMixer,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw CoreAudioError.missingProperty("Apple AUSpatialMixer")
        }

        var created: AudioUnit?
        let createStatus = AudioComponentInstanceNew(component, &created)
        guard createStatus == noErr, let unit = created else {
            throw CoreAudioError.osStatus(createStatus, "Discrete714 AudioComponentInstanceNew")
        }

        do {
            try applyFormatsAndParameters(to: unit, sampleRate: sr)
            let initStatus = AudioUnitInitialize(unit)
            guard initStatus == noErr else {
                throw CoreAudioError.osStatus(initStatus, "Discrete714 AudioUnitInitialize")
            }
            applySpatialParameters(to: unit)
            audioUnit = unit
        } catch {
            _ = AudioComponentInstanceDispose(unit)
            throw error
        }
    }

    private func applyFormatsAndParameters(to unit: AudioUnit, sampleRate sr: Double) throws {
        var busCount = UInt32(Self.busCount)
        var status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_ElementCount,
            kAudioUnitScope_Input,
            0,
            &busCount,
            UInt32(MemoryLayout<UInt32>.size)
        )
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Discrete714 SetElementCount")
        }

        var outputType = AUSpatialMixerOutputType.spatialMixerOutputType_Headphones.rawValue
        status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_SpatialMixerOutputType,
            kAudioUnitScope_Global,
            0,
            &outputType,
            UInt32(MemoryLayout<UInt32>.size)
        )
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Discrete714 SetOutputType")
        }

        var maxSlices = UInt32(maxFrames)
        status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global,
            0,
            &maxSlices,
            UInt32(MemoryLayout<UInt32>.size)
        )
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Discrete714 SetMaxFramesPerSlice")
        }

        var stereoOutFormat = AudioStreamBasicDescription(
            mSampleRate: sr,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            0,
            &stereoOutFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Discrete714 SetOutputFormat")
        }

        var monoInFormat = stereoOutFormat
        monoInFormat.mChannelsPerFrame = 1

        var algorithm = AUSpatializationAlgorithm.spatializationAlgorithm_HRTFHQ.rawValue
        var renderFlags = AUSpatialMixerRenderingFlags.spatialMixerRenderingFlags_InterAuralDelay.rawValue

        for bus in 0..<UInt32(Self.busCount) {
            status = AudioUnitSetProperty(
                unit,
                kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Input,
                bus,
                &monoInFormat,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            )
            guard status == noErr else {
                throw CoreAudioError.osStatus(status, "Discrete714 SetInputFormat bus \(bus)")
            }

            status = AudioUnitSetProperty(
                unit,
                kAudioUnitProperty_SpatializationAlgorithm,
                kAudioUnitScope_Input,
                bus,
                &algorithm,
                UInt32(MemoryLayout<UInt32>.size)
            )
            guard status == noErr else {
                throw CoreAudioError.osStatus(status, "Discrete714 SetAlgorithm bus \(bus)")
            }

            status = AudioUnitSetProperty(
                unit,
                kAudioUnitProperty_SpatialMixerRenderingFlags,
                kAudioUnitScope_Input,
                bus,
                &renderFlags,
                UInt32(MemoryLayout<UInt32>.size)
            )
            guard status == noErr else {
                throw CoreAudioError.osStatus(status, "Discrete714 SetRenderFlags bus \(bus)")
            }

            var callbackStruct = AURenderCallbackStruct(
                inputProc: discrete714InputCallback,
                inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
            )
            status = AudioUnitSetProperty(
                unit,
                kAudioUnitProperty_SetRenderCallback,
                kAudioUnitScope_Input,
                bus,
                &callbackStruct,
                UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            )
            guard status == noErr else {
                throw CoreAudioError.osStatus(status, "Discrete714 SetRenderCallback bus \(bus)")
            }
        }
    }

    private func applySpatialParameters(to unit: AudioUnit) {
        for bus in 0..<Self.busCount {
            let busElement = AudioUnitElement(bus)
            _ = AudioUnitSetParameter(unit, k3DMixerParam_Azimuth, kAudioUnitScope_Input, busElement, Self.azimuths[bus], 0)
            _ = AudioUnitSetParameter(unit, k3DMixerParam_Elevation, kAudioUnitScope_Input, busElement, Self.elevations[bus], 0)
            _ = AudioUnitSetParameter(unit, k3DMixerParam_Distance, kAudioUnitScope_Input, busElement, 2.0, 0)
            _ = AudioUnitSetParameter(unit, k3DMixerParam_Gain, kAudioUnitScope_Input, busElement, 3.0, 0)
        }
        _ = AudioUnitSetParameter(unit, k3DMixerParam_Gain, kAudioUnitScope_Output, 0, 0.0, 0)
    }

    private func disposeMixer() {
        if let unit = audioUnit {
            _ = AudioUnitUninitialize(unit)
            _ = AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
    }

    fileprivate func provideBusInput(bus: UInt32, frameCount: UInt32, ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
        guard let ioData else { return noErr }
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        guard buffers.count > 0, let dstRaw = buffers[0].mData else { return noErr }

        let requested = min(Int(frameCount), maxFrames)
        let available = min(requested, currentFrames)
        let dst = dstRaw.assumingMemoryBound(to: Float.self)

        let src: UnsafeMutablePointer<Float>
        switch bus {
        case 0: src = busLs
        case 1: src = busRs
        case 2: src = busLb
        case 3: src = busRb
        case 4: src = busTfl
        case 5: src = busTfr
        case 6: src = busTrl
        default: src = busTrr
        }

        if available > 0 {
            dst.update(from: src, count: available)
        }
        if requested > available {
            dst.advanced(by: available).update(repeating: 0, count: requested - available)
        }
        buffers[0].mDataByteSize = UInt32(requested * MemoryLayout<Float>.size)
        return noErr
    }
}

private func discrete714InputCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let engine = Unmanaged<Discrete71HRTFEngine>.fromOpaque(inRefCon).takeUnretainedValue()
    return engine.provideBusInput(bus: inBusNumber, frameCount: inNumberFrames, ioData: ioData)
}
