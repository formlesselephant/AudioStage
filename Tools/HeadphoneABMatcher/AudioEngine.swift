import AudioToolbox
import AVFAudio
import CoreAudio
import Foundation
import os

// MARK: - CoreAudio Device Listing

struct OutputDeviceInfo: Identifiable, Equatable, Hashable {
    let id: AudioDeviceID
    let name: String
    let nominalSampleRate: Double
}

enum CoreAudioDeviceCatalog {
    static func outputDevices() -> [OutputDeviceInfo] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0
        else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceIDs) == noErr else {
            return []
        }

        var result: [OutputDeviceInfo] = []
        for devID in deviceIDs {
            guard outputChannelCount(for: devID) > 0 else { continue }
            let name = deviceName(for: devID) ?? "Device \(devID)"
            let sr = nominalSampleRate(for: devID)
            result.append(OutputDeviceInfo(id: devID, name: name, nominalSampleRate: sr))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func outputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, rawPtr) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func deviceName(for deviceID: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &cfName) == noErr,
              let str = cfName?.takeRetainedValue()
        else { return nil }
        return str as String
    }

    private static func nominalSampleRate(for deviceID: AudioDeviceID) -> Double {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var sr: Float64 = 48_000
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &sr)
        return sr > 0 ? sr : 48_000
    }
}

// MARK: - 64-bit Float RBJ Biquad DSP

struct BiquadCoeffs {
    var b0: Double = 1.0
    var b1: Double = 0.0
    var b2: Double = 0.0
    var a1: Double = 0.0
    var a2: Double = 0.0

    static func make(kind: FilterKind, freq: Double, gainDB: Double, q: Double, sampleRate: Double) -> BiquadCoeffs {
        let clampedFreq = max(10.0, min(freq, sampleRate * 0.48))
        let clampedQ = max(0.1, min(q, 24.0))
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * .pi * clampedFreq / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * clampedQ)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch kind {
        case .pk:
            b0 = 1.0 + alpha * A
            b1 = -2.0 * cosW0
            b2 = 1.0 - alpha * A
            a0 = 1.0 + alpha / A
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha / A
        case .ls:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            b0 = A * ((A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha)
            b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosW0)
            b2 = A * ((A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha)
            a0 = (A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha
            a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosW0)
            a2 = (A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha
        case .hs:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            b0 = A * ((A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha)
            b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosW0)
            b2 = A * ((A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha)
            a0 = (A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha
            a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosW0)
            a2 = (A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha
        }
        return BiquadCoeffs(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
}

struct BiquadState {
    var z1: Double = 0.0
    var z2: Double = 0.0

    mutating func process(_ x: Double, c: BiquadCoeffs) -> Double {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }
}

// MARK: - Signal Modes & Shared Correlated Signal Bank

enum SignalMode: String, CaseIterable, Identifiable {
    case fullPink = "全频粉噪"
    case narrowband = "窄带粉噪 (选中频点)"
    case clickAlign = "脉冲哒声 (延时)"
    case manualSine = "手动纯音"
    case autoSweep = "45s 倍频扫频"
    case customFile = "本地音频"

    var id: String { rawValue }
}

enum EarRoute: String, CaseIterable, Identifiable {
    case left = "仅左耳"
    case right = "仅右耳"
    case both = "双耳"
    var id: String { rawValue }
}

enum PlaybackMode: String, CaseIterable, Identifiable {
    case simultaneous = "双耳"
    case soloA = "基准 A"
    case soloB = "待测 B"
    case autoAlternate = "2s 交替"
    var id: String { rawValue }
}

struct CustomAudioMetadata: Sendable {
    let fileName: String
    let durationSec: Double
    let sampleRate: Double
    let waveformPeaks: [Float]
}

/// Pre-rendered correlated mono buffers at 48 kHz so both headphones play the exact same noise waveform.
final class CorrelatedSignalBank: @unchecked Sendable {
    static let loopSR: Double = 48_000.0
    static let loopSeconds: Int = 12
    static let loopSamples: Int = Int(loopSR) * loopSeconds

    private let fullPinkBuffer: [Float]
    private var narrowbandBuffers: [Int: [Float]] = [:]
    private let fileLock = OSAllocatedUnfairLock()
    private var customBuffer: [Float] = []
    private var customSR: Double = 48_000.0
    private var customDurationSec: Double = 0.0
    private var customLoopStartSec: Double = 0.0
    private var customLoopEndSec: Double = 0.0
    private var customSeekOffsetSec: Double = 0.0

    init() {
        let full = Self.makePinkNoise(count: Self.loopSamples, seed: 4242)
        self.fullPinkBuffer = Self.normalizeLoop(full, targetDBFS: -18.0)

        // Pre-render 1/3-octave correlated narrowband buffers for all 15-band & 10-band center frequencies
        let presetFreqs = [
            32, 63, 125, 250, 500, 1000, 1600, 2000, 2500,
            3200, 4000, 5500, 7000, 8000, 8500, 11000, 15000, 16000
        ]
        for (idx, fc) in presetFreqs.enumerated() {
            let raw = Self.makePinkNoise(count: Self.loopSamples, seed: 5000 + UInt64(idx))
            let bp1 = Self.biquadBandpass(raw, freq: Double(fc), q: 2.15, sr: Self.loopSR)
            let bp2 = Self.biquadBandpass(bp1, freq: Double(fc), q: 2.15, sr: Self.loopSR)
            narrowbandBuffers[fc] = Self.normalizeLoop(bp2, targetDBFS: -18.0)
        }
    }

    func ensureNarrowbandBuffer(for freqHz: Double) {
        let key = Int(freqHz.rounded())
        let exists = fileLock.withLock { narrowbandBuffers[key] != nil }
        guard !exists else { return }
        let clamped = max(25.0, min(18_000.0, Double(key)))
        let raw = Self.makePinkNoise(count: Self.loopSamples, seed: 9000 + UInt64(key))
        let bp1 = Self.biquadBandpass(raw, freq: clamped, q: 2.15, sr: Self.loopSR)
        let bp2 = Self.biquadBandpass(bp1, freq: clamped, q: 2.15, sr: Self.loopSR)
        let rendered = Self.normalizeLoop(bp2, targetDBFS: -18.0)
        fileLock.withLock {
            narrowbandBuffers[key] = rendered
        }
    }

    func loadCustomAudioFile(url: URL) throws -> CustomAudioMetadata {
        let file = try AVAudioFile(forReading: url)
        let sr = file.processingFormat.sampleRate
        // Support up to 15 minutes of lossless audio so long reference tracks are never truncated
        let frames = AVAudioFrameCount(min(file.length, Int64(sr * 900)))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: file.processingFormat.channelCount),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
        else {
            throw NSError(domain: "HeadphoneABMatcher", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported audio format"])
        }
        try file.read(into: buf, frameCount: frames)
        let n = Int(buf.frameLength)
        var mono = [Float](repeating: 0, count: n)
        let chCount = Int(format.channelCount)
        if let chData = buf.floatChannelData {
            if chCount == 1 {
                for i in 0..<n { mono[i] = chData[0][i] }
            } else {
                for i in 0..<n { mono[i] = 0.5 * (chData[0][i] + chData[1][i]) }
            }
        }

        // Compute normalized 200-bin peak envelope for UI waveform preview
        let binCount = 200
        var peaks = [Float](repeating: 0, count: binCount)
        if n > 0 {
            for b in 0..<binCount {
                let startIdx = b * n / binCount
                let endIdx = max(startIdx + 1, (b + 1) * n / binCount)
                var maxAbs: Float = 0.0
                for i in startIdx..<min(endIdx, n) {
                    let a = abs(mono[i])
                    if a > maxAbs { maxAbs = a }
                }
                peaks[b] = maxAbs
            }
            let globalPeak = peaks.max() ?? 1.0
            if globalPeak > 1e-6 {
                for b in 0..<binCount { peaks[b] /= globalPeak }
            }
        }

        let duration = Double(n) / max(1.0, sr)
        let finalMono = mono
        fileLock.withLock {
            self.customBuffer = finalMono
            self.customSR = sr
            self.customDurationSec = duration
            self.customLoopStartSec = 0.0
            self.customLoopEndSec = duration
            self.customSeekOffsetSec = 0.0
        }
        return CustomAudioMetadata(
            fileName: url.lastPathComponent,
            durationSec: duration,
            sampleRate: sr,
            waveformPeaks: peaks
        )
    }

    func setCustomLoopRange(startSec: Double, endSec: Double, currentMasterTimeSec: Double) {
        fileLock.withLock {
            guard customDurationSec > 0 else { return }
            let curFileSec = currentCustomFileTimeLocked(masterTimeSec: currentMasterTimeSec)
            let minSpan = min(1.0, customDurationSec)
            let s = max(0.0, min(startSec, customDurationSec - minSpan))
            let e = max(s + minSpan, min(endSec, customDurationSec))
            customLoopStartSec = s
            customLoopEndSec = e
            let targetSec = (curFileSec >= s && curFileSec < e) ? curFileSec : s
            customSeekOffsetSec = (targetSec - s) - currentMasterTimeSec
        }
    }

    func seekCustomAudio(to targetSec: Double, currentMasterTimeSec: Double) {
        fileLock.withLock {
            guard customDurationSec > 0 else { return }
            let s = customLoopStartSec
            let e = max(s + 0.05, customLoopEndSec)
            let clamped = max(s, min(e - 0.001, targetSec))
            customSeekOffsetSec = (clamped - s) - currentMasterTimeSec
        }
    }

    func currentCustomFileTime(masterTimeSec: Double) -> Double {
        fileLock.withLock {
            currentCustomFileTimeLocked(masterTimeSec: masterTimeSec)
        }
    }

    private func currentCustomFileTimeLocked(masterTimeSec: Double) -> Double {
        guard customDurationSec > 0 else { return 0.0 }
        let s = customLoopStartSec
        let loopLen = max(0.05, customLoopEndSec - s)
        let u = masterTimeSec + customSeekOffsetSec
        let rem = u.truncatingRemainder(dividingBy: loopLen)
        let posInLoop = rem < 0 ? rem + loopLen : rem
        return s + posInLoop
    }

    private func readCustomSampleLocked(fileSec: Double) -> Double {
        let n = customBuffer.count
        guard n > 1 else { return 0.0 }
        let rawPos = max(0.0, min(Double(n - 1), fileSec * customSR))
        let i0 = min(n - 1, Int(rawPos))
        let i1 = min(n - 1, i0 + 1)
        let frac = rawPos - floor(rawPos)
        return Double(customBuffer[i0]) * (1.0 - frac) + Double(customBuffer[i1]) * frac
    }

    func sample(mode: SignalMode, timeSec: Double, manualSineHz: Double, narrowbandFreqHz: Double) -> Double {
        let t = max(0.0, timeSec)
        switch mode {
        case .fullPink:
            return readLoop(fullPinkBuffer, t: t)
        case .narrowband:
            let key = Int(narrowbandFreqHz.rounded())
            let buf: [Float]? = fileLock.withLock {
                if let exact = narrowbandBuffers[key] { return exact }
                var bestKey = 1000
                var bestDist = Int.max
                for k in narrowbandBuffers.keys {
                    let d = abs(k - key)
                    if d < bestDist { bestDist = d; bestKey = k }
                }
                return narrowbandBuffers[bestKey]
            }
            guard let buf else { return 0.0 }
            return readLoop(buf, t: t)
        case .clickAlign:
            let period = 0.8
            let phase = t.truncatingRemainder(dividingBy: period)
            let clickDur = 0.0015
            if phase < clickDur {
                let win = 0.5 * (1.0 - cos(2.0 * .pi * phase / clickDur))
                return 0.35 * win * sin(2.0 * .pi * 2200.0 * phase)
            }
            return 0.0
        case .manualSine:
            return 0.10 * sin(2.0 * .pi * manualSineHz * t)
        case .autoSweep:
            let dur = 45.0
            let tl = t.truncatingRemainder(dividingBy: dur)
            let f0 = 31.25
            let f1 = 16000.0
            let k = log(f1 / f0)
            let phase = 2.0 * .pi * f0 * dur / k * (exp(k * tl / dur) - 1.0)
            var env = 1.0
            if tl < 0.05 { env = tl / 0.05 }
            else if tl > dur - 0.05 { env = (dur - tl) / 0.05 }
            return 0.10 * env * sin(phase)
        case .customFile:
            return fileLock.withLock {
                let n = customBuffer.count
                guard n > 1, customDurationSec > 0 else { return 0.0 }
                let s = customLoopStartSec
                let e = max(s + 0.05, customLoopEndSec)
                let loopLen = e - s
                let u = t + customSeekOffsetSec
                let rem = u.truncatingRemainder(dividingBy: loopLen)
                let posInLoop = rem < 0 ? rem + loopLen : rem
                let fileSec = s + posInLoop
                var sampleVal = readCustomSampleLocked(fileSec: fileSec)
                // Click-free 10 ms raised-cosine fade at loop boundaries (deterministic across both channels)
                let fadeSec = min(0.010, loopLen * 0.1)
                if fadeSec > 1e-4 {
                    if posInLoop < fadeSec {
                        sampleVal *= 0.5 * (1.0 - cos(.pi * posInLoop / fadeSec))
                    } else if posInLoop > loopLen - fadeSec {
                        sampleVal *= 0.5 * (1.0 - cos(.pi * (loopLen - posInLoop) / fadeSec))
                    }
                }
                return sampleVal
            }
        }
    }

    private func readLoop(_ buf: [Float], t: Double) -> Double {
        let n = buf.count
        guard n > 1 else { return 0.0 }
        let pos = (t * Self.loopSR).truncatingRemainder(dividingBy: Double(n))
        let i0 = Int(pos) % n
        let i1 = (i0 + 1) % n
        let frac = pos - floor(pos)
        return Double(buf[i0]) * (1.0 - frac) + Double(buf[i1]) * frac
    }

    private static func makePinkNoise(count: Int, seed: UInt64) -> [Double] {
        var state = seed
        func nextUniform() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        }
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0
        var out = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let u1 = max(1e-9, nextUniform())
            let u2 = nextUniform()
            let w = sqrt(-2.0 * log(u1)) * cos(2.0 * .pi * u2)
            b0 = 0.99886 * b0 + w * 0.0555179
            b1 = 0.99332 * b1 + w * 0.0750759
            b2 = 0.96900 * b2 + w * 0.1538520
            b3 = 0.86650 * b3 + w * 0.3104856
            b4 = 0.55000 * b4 + w * 0.5329522
            b5 = -0.7616 * b5 - w * 0.0168980
            out[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362
            b6 = w * 0.115926
        }
        return out
    }

    private static func biquadBandpass(_ x: [Double], freq: Double, q: Double, sr: Double) -> [Double] {
        let w0 = 2.0 * .pi * freq / sr
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        let b0 = alpha / a0
        let b2 = -alpha / a0
        let a1 = (-2.0 * cos(w0)) / a0
        let a2 = (1.0 - alpha) / a0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        var out = [Double](repeating: 0, count: x.count)
        for i in 0..<x.count {
            let x0 = x[i]
            let y0 = b0 * x0 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            out[i] = y0
        }
        return out
    }

    private static func normalizeLoop(_ x: [Double], targetDBFS: Double) -> [Float] {
        let n = x.count
        var sumSq = 0.0
        for v in x { sumSq += v * v }
        let rms = sqrt(sumSq / Double(max(n, 1)))
        var gain = rms > 0 ? pow(10.0, targetDBFS / 20.0) / rms : 1.0
        let maxAbs = x.reduce(0.0) { max($0, abs($1)) }
        let peakLim = pow(10.0, -4.5 / 20.0)
        if maxAbs * gain > peakLim {
            gain = peakLim / maxAbs
        }
        let fade = 2048
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            out[i] = Float(x[i] * gain)
        }
        for i in 0..<fade {
            let w = Float(i) / Float(fade)
            out[i] = out[i] * w + out[n - fade + i] * (1.0 - w)
        }
        return out
    }
}

// MARK: - Monotonic Shared Host Clock

enum HostClock {
    static func nowSec() -> Double {
        Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) * 1e-9
    }

    static func toSec(_ hostTime: UInt64) -> Double {
        Double(AudioConvertHostTimeToNanos(hostTime)) * 1e-9
    }
}

// MARK: - Single AUHAL Output Channel

final class HALOutputChannel: @unchecked Sendable {
    let isChannelB: Bool
    private let bank: CorrelatedSignalBank
    private var audioUnit: AudioUnit?
    private(set) var actualSampleRate: Double = 48_000.0
    private(set) var isRunning = false

    private let lock = OSAllocatedUnfairLock()
    private var coeffs: [BiquadCoeffs] = []
    private var states: [BiquadState] = []
    private var totalLinearGain: Double = 1.0
    private var delaySec: Double = 0.0
    private var earRoute: EarRoute = .left
    private var signalMode: SignalMode = .narrowband
    private var manualSineHz: Double = 1000.0
    private var narrowbandFreqHz: Double = 1000.0
    private var playbackMode: PlaybackMode = .simultaneous
    private var masterLinearGain: Double = 0.25
    private var startHostSec: Double = 0.0
    private var phaseSec: Double = 0.0
    private var pllInitialized: Bool = false
    private var filteredErrSec: Double = 0.0
    private var lastDriftMS: Double = 0.0
    private var smoothMuteGain: Double = 1.0
    private var peakMeter: Float = 0.0

    init(isChannelB: Bool, bank: CorrelatedSignalBank) {
        self.isChannelB = isChannelB
        self.bank = bank
    }

    func updateParameters(
        preset: ZLPreset,
        deltaBands: [BiquadBand],
        deltaBypass: Bool,
        levelTrimDB: Double,
        delayMS: Double,
        earRoute: EarRoute,
        signalMode: SignalMode,
        manualSineHz: Double,
        narrowbandFreqHz: Double,
        playbackMode: PlaybackMode,
        masterVolumeDB: Double
    ) {
        let sr = actualSampleRate
        var allBands = preset.bands
        if isChannelB && !deltaBypass {
            allBands.append(contentsOf: deltaBands.filter { $0.enabled && abs($0.gain) >= 0.01 })
        }
        let newCoeffs = allBands.map {
            BiquadCoeffs.make(kind: $0.type, freq: $0.freq, gainDB: $0.gain, q: $0.q, sampleRate: sr)
        }
        let linGain = pow(10.0, (preset.preampDB + levelTrimDB) / 20.0)
        let masterLin = pow(10.0, masterVolumeDB / 20.0)

        lock.withLock {
            if self.coeffs.count != newCoeffs.count {
                self.states = [BiquadState](repeating: BiquadState(), count: newCoeffs.count)
            }
            self.coeffs = newCoeffs
            self.totalLinearGain = linGain
            self.delaySec = max(0.0, delayMS / 1000.0)
            self.earRoute = earRoute
            self.signalMode = signalMode
            self.manualSineHz = manualSineHz
            self.narrowbandFreqHz = narrowbandFreqHz
            self.playbackMode = playbackMode
            self.masterLinearGain = masterLin
        }
    }

    func consumePeakDB() -> Double {
        let p = lock.withLock {
            let v = peakMeter
            peakMeter = 0.0
            return v
        }
        return p > 1e-6 ? 20.0 * log10(Double(p)) : -96.0
    }

    func currentDriftMS() -> Double {
        lock.withLock { lastDriftMS }
    }

    func resync(sharedStartHostTime: Double) {
        lock.withLock {
            self.startHostSec = sharedStartHostTime
            self.phaseSec = 0.0
            self.pllInitialized = false
            self.filteredErrSec = 0.0
            self.lastDriftMS = 0.0
        }
    }

    func currentElapsedTimeSec() -> Double {
        lock.withLock { phaseSec }
    }

    func start(deviceID: AudioDeviceID, sharedStartHostTime: Double) throws {
        stop()

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let comp = AudioComponentFindNext(nil, &desc) else {
            throw NSError(domain: "HALOutput", code: 1, userInfo: [NSLocalizedDescriptionKey: "HALOutput AU not found"])
        }
        var au: AudioUnit?
        let s1 = AudioComponentInstanceNew(comp, &au)
        guard s1 == noErr, let unit = au else {
            throw NSError(domain: "HALOutput", code: Int(s1), userInfo: [NSLocalizedDescriptionKey: "Failed to create HALOutput"])
        }

        var dev = deviceID
        let s2 = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &dev,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard s2 == noErr else {
            AudioComponentInstanceDispose(unit)
            throw NSError(domain: "HALOutput", code: Int(s2), userInfo: [NSLocalizedDescriptionKey: "Failed to bind device \(deviceID) (OSStatus \(s2))"])
        }

        var hwFormat = AudioStreamBasicDescription()
        var fmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &hwFormat, &fmtSize) == noErr,
           hwFormat.mSampleRate > 0 {
            actualSampleRate = hwFormat.mSampleRate
        } else {
            actualSampleRate = 48_000.0
        }

        var streamFmt = AudioStreamBasicDescription(
            mSampleRate: actualSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        let s3 = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &streamFmt,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard s3 == noErr else {
            AudioComponentInstanceDispose(unit)
            throw NSError(domain: "HALOutput", code: Int(s3), userInfo: [NSLocalizedDescriptionKey: "Failed to set stream format (OSStatus \(s3))"])
        }

        lock.withLock {
            self.startHostSec = sharedStartHostTime
            self.phaseSec = 0.0
            self.pllInitialized = false
            self.filteredErrSec = 0.0
            self.lastDriftMS = 0.0
            self.states = [BiquadState](repeating: BiquadState(), count: self.coeffs.count)
            self.smoothMuteGain = 0.0
        }

        var cb = AURenderCallbackStruct(
            inputProc: halRenderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        let s4 = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &cb,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )
        guard s4 == noErr else {
            AudioComponentInstanceDispose(unit)
            throw NSError(domain: "HALOutput", code: Int(s4), userInfo: [NSLocalizedDescriptionKey: "Failed to set render callback"])
        }

        let s5 = AudioUnitInitialize(unit)
        guard s5 == noErr else {
            AudioComponentInstanceDispose(unit)
            throw NSError(domain: "HALOutput", code: Int(s5), userInfo: [NSLocalizedDescriptionKey: "AudioUnitInitialize failed (OSStatus \(s5))"])
        }

        let s6 = AudioOutputUnitStart(unit)
        guard s6 == noErr else {
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            throw NSError(domain: "HALOutput", code: Int(s6), userInfo: [NSLocalizedDescriptionKey: "AudioOutputUnitStart failed (OSStatus \(s6))"])
        }

        audioUnit = unit
        isRunning = true
    }

    func stop() {
        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
        isRunning = false
    }

    deinit {
        stop()
    }

    fileprivate func render(frameCount: Int, timeStamp: UnsafePointer<AudioTimeStamp>, ioData: UnsafeMutablePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(ioData)
        guard abl.count >= 2,
              let ptrL = abl[0].mData?.assumingMemoryBound(to: Float.self),
              let ptrR = abl[1].mData?.assumingMemoryBound(to: Float.self)
        else { return }

        let hostSec: Double
        if (timeStamp.pointee.mFlags.rawValue & AudioTimeStampFlags.hostTimeValid.rawValue) != 0,
           timeStamp.pointee.mHostTime > 0 {
            hostSec = HostClock.toSec(timeStamp.pointee.mHostTime)
        } else {
            hostSec = HostClock.nowSec()
        }

        let sr = actualSampleRate
        let invSR = 1.0 / sr

        lock.lock()
        defer { lock.unlock() }

        let targetElapsed = max(0.0, hostSec - startHostSec)
        if !pllInitialized {
            phaseSec = targetElapsed
            filteredErrSec = 0.0
            lastDriftMS = 0.0
            pllInitialized = true
        }

        let rawErr = targetElapsed - phaseSec
        let dt: Double
        if abs(rawErr) > 0.050 {
            // Hard snap on sleep/wake or large scheduling stall (> 50 ms)
            phaseSec = targetElapsed
            filteredErrSec = 0.0
            lastDriftMS = 0.0
            dt = invSR
        } else {
            // Smooth out USB/CoreAudio callback jitter (250 ms LPF) and steer rate within ±500 ppm
            let blockDur = Double(frameCount) * invSR
            let errAlpha = 1.0 - exp(-blockDur / 0.25)
            filteredErrSec += (rawErr - filteredErrSec) * errAlpha
            lastDriftMS = filteredErrSec * 1000.0
            let rateCorr = max(-0.0005, min(0.0005, filteredErrSec * 0.5))
            dt = invSR * (1.0 + rateCorr)
        }

        let blockStartSec = phaseSec
        let baseTime = blockStartSec - delaySec
        phaseSec += Double(frameCount) * dt

        let targetMute: Double
        switch playbackMode {
        case .simultaneous:
            targetMute = 1.0
        case .soloA:
            targetMute = isChannelB ? 0.0 : 1.0
        case .soloB:
            targetMute = isChannelB ? 1.0 : 0.0
        case .autoAlternate:
            let cycle = Int(floor(max(0.0, blockStartSec) / 2.0)) % 2
            targetMute = (cycle == 0) ? (isChannelB ? 0.0 : 1.0) : (isChannelB ? 1.0 : 0.0)
        }

        let alpha = 1.0 - exp(-1.0 / (0.015 * sr))
        let gainScale = totalLinearGain * masterLinearGain
        let nFilters = coeffs.count
        var localPeak: Float = 0.0

        for i in 0..<frameCount {
            smoothMuteGain += (targetMute - smoothMuteGain) * alpha
            let t = baseTime + Double(i) * dt
            var x = bank.sample(mode: signalMode, timeSec: t, manualSineHz: manualSineHz, narrowbandFreqHz: narrowbandFreqHz)
            for f in 0..<nFilters {
                x = states[f].process(x, c: coeffs[f])
            }
            var y = x * gainScale * smoothMuteGain
            if y > 0.98 { y = 0.98 }
            else if y < -0.98 { y = -0.98 }

            let fy = Float(y)
            let ay = abs(fy)
            if ay > localPeak { localPeak = ay }

            switch earRoute {
            case .left:
                ptrL[i] = fy
                ptrR[i] = 0.0
            case .right:
                ptrL[i] = 0.0
                ptrR[i] = fy
            case .both:
                ptrL[i] = fy
                ptrR[i] = fy
            }
        }
        if localPeak > peakMeter { peakMeter = localPeak }
    }
}

private func halRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    guard let ioData else { return noErr }
    let channel = Unmanaged<HALOutputChannel>.fromOpaque(inRefCon).takeUnretainedValue()
    channel.render(frameCount: Int(inNumberFrames), timeStamp: inTimeStamp, ioData: ioData)
    return noErr
}
