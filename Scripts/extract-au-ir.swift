#!/usr/bin/env swift
import Accelerate
import AudioToolbox
import AVFAudio
import Foundation

// MARK: - CLI Arguments

struct Config {
    var name: String = "TMA2_Raw"
    var pluginID: String = "aufx-Aeq1-Aiai"
    var sampleRate: Double = 48_000
    var fftLength: Int = 65_536
    var statePath: String?
    var outDir: String?
}

func parseArgs() -> Config {
    var cfg = Config()
    let args = Array(CommandLine.arguments.dropFirst())
    var i = 0
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "--name", "-n":
            i += 1
            if i < args.count { cfg.name = args[i] }
        case "--plugin", "-p":
            i += 1
            if i < args.count { cfg.pluginID = args[i] }
        case "--sr":
            i += 1
            if i < args.count, let v = Double(args[i]), v > 0 { cfg.sampleRate = v }
        case "--length":
            i += 1
            if i < args.count, let v = Int(args[i]), v >= 4096, (v & (v - 1)) == 0 {
                cfg.fftLength = v
            }
        case "--state":
            i += 1
            if i < args.count { cfg.statePath = args[i] }
        case "--out", "-o":
            i += 1
            if i < args.count { cfg.outDir = args[i] }
        case "--help", "-h":
            print("""
            Usage: swift Scripts/extract-au-ir.swift --name <label> [options]

            Options:
              --name, -n <label>       Output file prefix (e.g. TMA2_S05_E08_EQMachine)
              --plugin, -p <id>        AU plugin ID in type-sub-mfr format (default: aufx-Aeq1-Aiai)
              --sr <Hz>                Sample rate (default: 48000)
              --length <samples>       Power-of-2 IR/FFT length (default: 65536)
              --state <path>           Path to saved AudioStage fullState .plist
              --out, -o <dir>          Output directory (default: ~/Library/Application Support/AudioStage/Experiments/AU_Extracts)
            """)
            exit(0)
        default:
            break
        }
        i += 1
    }
    return cfg
}

func fourCC(_ s: String) -> OSType? {
    let bytes = Array(s.utf8)
    guard bytes.count == 4 else { return nil }
    return (OSType(bytes[0]) << 24)
        | (OSType(bytes[1]) << 16)
        | (OSType(bytes[2]) << 8)
        | OSType(bytes[3])
}

func parseComponentDescription(_ pluginID: String) -> AudioComponentDescription? {
    let parts = pluginID.split(separator: "-").map(String.init)
    guard parts.count == 3,
          let cType = fourCC(parts[0]),
          let cSub = fourCC(parts[1]),
          let cMfr = fourCC(parts[2])
    else { return nil }
    return AudioComponentDescription(
        componentType: cType,
        componentSubType: cSub,
        componentManufacturer: cMfr,
        componentFlags: 0,
        componentFlagsMask: 0
    )
}

// MARK: - FFT Helper (vDSP)

struct Spectrum {
    let magDB: [Double]   // length N/2 + 1
    let phaseDeg: [Double]
}

func computeSpectrum(_ signal: [Float]) -> Spectrum {
    let n = signal.count
    let half = n / 2
    let log2n = vDSP_Length(log2(Double(n)))
    guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
        fatalError("Failed to create vDSP FFT setup")
    }
    defer { vDSP_destroy_fftsetup(setup) }

    var realp = [Float](repeating: 0, count: half)
    var imagp = [Float](repeating: 0, count: half)

    realp.withUnsafeMutableBufferPointer { rBuf in
        imagp.withUnsafeMutableBufferPointer { iBuf in
            var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
            signal.withUnsafeBufferPointer { sBuf in
                sBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complexPtr in
                    vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(half))
                }
            }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        }
    }

    // Apple vDSP_fft_zrip scales forward FFT by 2.0
    var magDB = [Double](repeating: -200.0, count: half + 1)
    var phaseDeg = [Double](repeating: 0.0, count: half + 1)

    let dc = Double(realp[0]) * 0.5
    magDB[0] = 20.0 * log10(max(abs(dc), 1e-10))
    phaseDeg[0] = dc >= 0 ? 0.0 : 180.0

    let nyq = Double(imagp[0]) * 0.5
    magDB[half] = 20.0 * log10(max(abs(nyq), 1e-10))
    phaseDeg[half] = nyq >= 0 ? 0.0 : 180.0

    for k in 1..<half {
        let re = Double(realp[k]) * 0.5
        let im = Double(imagp[k]) * 0.5
        let mag = hypot(re, im)
        magDB[k] = 20.0 * log10(max(mag, 1e-10))
        phaseDeg[k] = atan2(im, re) * 180.0 / .pi
    }

    return Spectrum(magDB: magDB, phaseDeg: phaseDeg)
}

func interpBin(_ values: [Double], freq: Double, sampleRate: Double, fftLength: Int) -> Double {
    let binF = freq * Double(fftLength) / sampleRate
    let maxIdx = values.count - 1
    let idx0 = max(0, min(maxIdx - 1, Int(floor(binF))))
    let frac = max(0.0, min(1.0, binF - Double(idx0)))
    return values[idx0] * (1.0 - frac) + values[idx0 + 1] * frac
}

// MARK: - Main Extraction

let cfg = parseArgs()
guard let desc = parseComponentDescription(cfg.pluginID) else {
    fputs("Error: Invalid --plugin ID '\(cfg.pluginID)'. Expected format like aufx-Aeq1-Aiai\n", stderr)
    exit(1)
}

let home = FileManager.default.homeDirectoryForCurrentUser
let appSupport = home.appendingPathComponent("Library/Application Support/AudioStage", isDirectory: true)
let stateURL = cfg.statePath.map { URL(fileURLWithPath: $0) }
    ?? appSupport.appendingPathComponent("PluginStates/\(cfg.pluginID).plist")
let outDirURL = cfg.outDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? appSupport.appendingPathComponent("Experiments/AU_Extracts", isDirectory: true)

guard FileManager.default.fileExists(atPath: stateURL.path) else {
    fputs("Error: State plist not found at \(stateURL.path)\n", stderr)
    fputs("Tip: Open \(cfg.pluginID) in AudioStage, adjust it, then switch plugin or wait 1s so AudioStage saves its state.\n", stderr)
    exit(1)
}

var finished = false
var exitCode: Int32 = 0

Task { @MainActor in
    do {
        try FileManager.default.createDirectory(at: outDirURL, withIntermediateDirectories: true)

        print("Loading AU component \(cfg.pluginID) ...")
        let unit = try await AUAudioUnit.instantiate(with: desc, options: [])
        print("Instantiated: \(unit.audioUnitName ?? cfg.pluginID) (\(unit.manufacturerName ?? "Unknown"))")

        guard let format = AVAudioFormat(standardFormatWithSampleRate: cfg.sampleRate, channels: 2) else {
            throw NSError(domain: "ExtractAUIR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid audio format"])
        }

        let blockFrames: Int = 512
        try unit.inputBusses[0].setFormat(format)
        try unit.outputBusses[0].setFormat(format)
        unit.inputBusses[0].isEnabled = true
        unit.outputBusses[0].isEnabled = true
        unit.maximumFramesToRender = AUAudioFrameCount(blockFrames)
        unit.shouldBypassEffect = false

        let stateData = try Data(contentsOf: stateURL)
        guard let plist = try PropertyListSerialization.propertyList(
            from: stateData, options: [], format: nil
        ) as? [String: Any] else {
            throw NSError(domain: "ExtractAUIR", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to parse state plist"])
        }
        unit.fullState = plist
        try unit.allocateRenderResources()
        defer { unit.deallocateRenderResources() }

        var metaLines: [String] = []
        metaLines.append("Plugin: \(unit.audioUnitName ?? cfg.pluginID) (\(cfg.pluginID))")
        if let params = unit.parameterTree?.allParameters, !params.isEmpty {
            print("\nActive AU Parameters:")
            metaLines.append("\n[AUParameterTree]")
            for p in params {
                let rawVal = p.value
                var label = String(format: "%.2f", rawVal)
                if let choices = p.valueStrings, !choices.isEmpty {
                    let idx = Int(round(rawVal - p.minValue))
                    if idx >= 0 && idx < choices.count {
                        label = choices[idx]
                    }
                }
                let paddedName = p.displayName.padding(toLength: 18, withPad: " ", startingAt: 0)
                let paddedVal = label.padding(toLength: 16, withPad: " ", startingAt: 0)
                let line = String(format: "  %@ = %@ (raw: %.3f)", paddedName, paddedVal, rawVal)
                print(line)
                metaLines.append(line)
            }
        }
        if let xmlData = plist["jucePluginState"] as? Data,
           let xmlStr = String(data: xmlData, encoding: .utf8) {
            let trimmed = xmlStr.trimmingCharacters(in: .whitespacesAndNewlines)
            print("\nSaved Plugin XML State:\n\(trimmed)")
            metaLines.append("\n[jucePluginState XML]")
            metaLines.append(trimmed)
        }

        let latencySec = unit.latency
        let tailSec = unit.tailTime
        print(String(format: "Sample Rate: %.0f Hz | Latency: %.3f ms (%d samples) | Tail: %.3f ms",
                     cfg.sampleRate, latencySec * 1000.0, Int(round(latencySec * cfg.sampleRate)), tailSec * 1000.0))

        let renderBlock = unit.renderBlock
        let warmupFrames = 4096
        let totalCaptureFrames = cfg.fftLength
        var outL = [Float](repeating: 0, count: totalCaptureFrames)
        var outR = [Float](repeating: 0, count: totalCaptureFrames)

        var inLBlock = [Float](repeating: 0, count: blockFrames)
        var inRBlock = [Float](repeating: 0, count: blockFrames)
        var outLBlock = [Float](repeating: 0, count: blockFrames)
        var outRBlock = [Float](repeating: 0, count: blockFrames)

        func renderOneBlock(sampleTime: Double, impulseAtZero: Bool) throws {
            inLBlock.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
            inRBlock.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
            if impulseAtZero {
                inLBlock[0] = 1.0
                inRBlock[0] = 1.0
            }
            outLBlock.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
            outRBlock.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }

            var ts = AudioTimeStamp()
            ts.mSampleTime = sampleTime
            ts.mFlags = .sampleTimeValid

            var flags = AudioUnitRenderActionFlags()
            let status: OSStatus = outLBlock.withUnsafeMutableBufferPointer { oL in
                outRBlock.withUnsafeMutableBufferPointer { oR in
                    inLBlock.withUnsafeBufferPointer { iL in
                        inRBlock.withUnsafeBufferPointer { iR in
                            let srcL = iL.baseAddress!
                            let srcR = iR.baseAddress!
                            let outABL = AudioBufferList.allocate(maximumBuffers: 2)
                            defer { free(outABL.unsafeMutablePointer) }
                            outABL[0] = AudioBuffer(
                                mNumberChannels: 1,
                                mDataByteSize: UInt32(blockFrames * MemoryLayout<Float>.size),
                                mData: oL.baseAddress
                            )
                            outABL[1] = AudioBuffer(
                                mNumberChannels: 1,
                                mDataByteSize: UInt32(blockFrames * MemoryLayout<Float>.size),
                                mData: oR.baseAddress
                            )

                            let pullBlock: AURenderPullInputBlock = { _, _, frameCount, _, inputDataList in
                                let count = Int(frameCount)
                                let byteSize = count * MemoryLayout<Float>.size
                                let abl = UnsafeMutableAudioBufferListPointer(inputDataList)
                                if abl.count >= 2, let dstL = abl[0].mData, let dstR = abl[1].mData {
                                    memcpy(dstL, srcL, byteSize)
                                    memcpy(dstR, srcR, byteSize)
                                }
                                return noErr
                            }

                            return renderBlock(&flags, &ts, AUAudioFrameCount(blockFrames), 0, outABL.unsafeMutablePointer, pullBlock)
                        }
                    }
                }
            }
            if status != noErr {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                    NSLocalizedDescriptionKey: "AU renderBlock failed with OSStatus \(status)"
                ])
            }
        }

        // 1. Warm-up silence
        var currentSample: Double = 0
        for _ in 0..<(warmupFrames / blockFrames) {
            try renderOneBlock(sampleTime: currentSample, impulseAtZero: false)
            currentSample += Double(blockFrames)
        }

        // 2. Capture impulse response
        var offset = 0
        while offset < totalCaptureFrames {
            try renderOneBlock(sampleTime: currentSample, impulseAtZero: offset == 0)
            for j in 0..<blockFrames {
                outL[offset + j] = outLBlock[j]
                outR[offset + j] = outRBlock[j]
            }
            offset += blockFrames
            currentSample += Double(blockFrames)
        }

        // 3. Save 32-bit float stereo WAV
        let wavURL = outDirURL.appendingPathComponent("\(cfg.name)_IR.wav")
        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: cfg.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let pcmBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalCaptureFrames))!
        pcmBuf.frameLength = AVAudioFrameCount(totalCaptureFrames)
        let ch0 = pcmBuf.floatChannelData![0]
        let ch1 = pcmBuf.floatChannelData![1]
        _ = outL.withUnsafeBufferPointer { memcpy(ch0, $0.baseAddress!, totalCaptureFrames * MemoryLayout<Float>.size) }
        _ = outR.withUnsafeBufferPointer { memcpy(ch1, $0.baseAddress!, totalCaptureFrames * MemoryLayout<Float>.size) }

        if FileManager.default.fileExists(atPath: wavURL.path) {
            try FileManager.default.removeItem(at: wavURL)
        }
        let audioFile = try AVAudioFile(forWriting: wavURL, settings: wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try audioFile.write(from: pcmBuf)

        // 4. Snapshot exact plugin state plist & readable metadata
        let snapURL = outDirURL.appendingPathComponent("\(cfg.name)_state_snapshot.plist")
        try stateData.write(to: snapURL, options: .atomic)
        let metaURL = outDirURL.appendingPathComponent("\(cfg.name)_meta.txt")
        try (metaLines.joined(separator: "\n") + "\n").write(to: metaURL, atomically: true, encoding: .utf8)

        // 5. Compute FFT & write 512-point log-spaced FR CSV (20 Hz - 20 kHz)
        let specL = computeSpectrum(outL)
        let specR = computeSpectrum(outR)

        let numPts = 512
        let fMin = 20.0
        let fMax = min(20_000.0, cfg.sampleRate * 0.49)
        var csvLines = ["freq_hz,mag_l_db,mag_r_db,mag_avg_db,phase_l_deg,phase_r_deg"]
        var maxLRDiff = 0.0
        var maxGainDB = -200.0

        for idx in 0..<numPts {
            let t = Double(idx) / Double(numPts - 1)
            let f = fMin * pow(fMax / fMin, t)
            let ml = interpBin(specL.magDB, freq: f, sampleRate: cfg.sampleRate, fftLength: totalCaptureFrames)
            let mr = interpBin(specR.magDB, freq: f, sampleRate: cfg.sampleRate, fftLength: totalCaptureFrames)
            let mavg = 0.5 * (ml + mr)
            let pl = interpBin(specL.phaseDeg, freq: f, sampleRate: cfg.sampleRate, fftLength: totalCaptureFrames)
            let pr = interpBin(specR.phaseDeg, freq: f, sampleRate: cfg.sampleRate, fftLength: totalCaptureFrames)
            maxLRDiff = max(maxLRDiff, abs(ml - mr))
            maxGainDB = max(maxGainDB, mavg)
            csvLines.append(String(format: "%.3f,%.4f,%.4f,%.4f,%.2f,%.2f", f, ml, mr, mavg, pl, pr))
        }

        let csvURL = outDirURL.appendingPathComponent("\(cfg.name)_FR.csv")
        try (csvLines.joined(separator: "\n") + "\n").write(to: csvURL, atomically: true, encoding: .utf8)

        // 6. Print quick diagnostic summary
        var peakIdx = 0
        var peakAbs: Float = 0
        for idx in 0..<totalCaptureFrames {
            let v = max(abs(outL[idx]), abs(outR[idx]))
            if v > peakAbs {
                peakAbs = v
                peakIdx = idx
            }
        }

        print("\n=== Extraction Complete ===")
        print("WAV:   \(wavURL.path)")
        print("CSV:   \(csvURL.path)")
        print("State: \(snapURL.path)")
        print(String(format: "Peak Impulse: sample #%d (%.4f) | Max FR Gain: %+.2f dB | Max L/R Diff: %.3f dB",
                     peakIdx, peakAbs, maxGainDB, maxLRDiff))

        let checkFreqs = [31.5, 63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0]
        print("\nOctave Magnitude Preview (Avg L/R):")
        let summary = checkFreqs.map { f -> String in
            let m = 0.5 * (
                interpBin(specL.magDB, freq: f, sampleRate: cfg.sampleRate, fftLength: totalCaptureFrames)
                + interpBin(specR.magDB, freq: f, sampleRate: cfg.sampleRate, fftLength: totalCaptureFrames)
            )
            let label = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(round(f)))"
            return String(format: "%@:%+.1f", label, m)
        }.joined(separator: " | ")
        print("  \(summary) dB")
    } catch {
        fputs("Extraction failed: \(error.localizedDescription)\n", stderr)
        exitCode = 1
    }
    DispatchQueue.main.async { finished = true }
}

while !finished {
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
}
exit(exitCode)
