import Foundation

enum FilterKind: String, Codable, CaseIterable, Identifiable {
    case pk = "PK"
    case ls = "LS"
    case hs = "HS"

    var id: String { rawValue }

    var zlFilterTypeValue: Double {
        switch self {
        case .pk: return 0.0
        case .ls: return 1.0
        case .hs: return 3.0
        }
    }
}

struct BiquadBand: Codable, Identifiable, Equatable, Hashable {
    var id: Int
    var enabled: Bool
    var type: FilterKind
    var freq: Double
    var gain: Double
    var q: Double
}

struct ZLPreset: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let path: String
    let preampDB: Double
    let bands: [BiquadBand]

    static let flat = ZLPreset(
        id: "__flat__",
        name: "Flat (Bypass / 0 dB)",
        path: "",
        preampDB: 0.0,
        bands: []
    )
}

struct DeltaExportPayload: Codable {
    let timestamp: String
    let referenceDevice: String
    let referencePreset: String
    let targetDevice: String
    let targetBasePreset: String
    let levelTrimA_dB: Double
    let levelTrimB_dB: Double
    let delayA_ms: Double
    let delayB_ms: Double
    let deltaBands: [BiquadBand]
}

enum BiquadMath {
    static func magnitudeDB(bands: [BiquadBand], freq: Double, sampleRate: Double = 48_000.0) -> Double {
        let w = 2.0 * .pi * freq / sampleRate
        let cosW = cos(w)
        let cos2W = cos(2.0 * w)
        let sinW = sin(w)
        let sin2W = sin(2.0 * w)
        var totalDB = 0.0

        for b in bands where b.enabled && abs(b.gain) >= 0.005 {
            let c = BiquadCoeffs.make(kind: b.type, freq: b.freq, gainDB: b.gain, q: b.q, sampleRate: sampleRate)
            let numRe = c.b0 + c.b1 * cosW + c.b2 * cos2W
            let numIm = -(c.b1 * sinW + c.b2 * sin2W)
            let denRe = 1.0 + c.a1 * cosW + c.a2 * cos2W
            let denIm = -(c.a1 * sinW + c.a2 * sin2W)
            let numSq = numRe * numRe + numIm * numIm
            let denSq = max(1e-20, denRe * denRe + denIm * denIm)
            totalDB += 10.0 * log10(max(1e-20, numSq / denSq))
        }
        return totalDB
    }

    static func computeSafePreampDB(bands: [BiquadBand], headroomDB: Double = 2.0) -> Double {
        var maxPeak = 0.0
        let n = 600
        let fMin = 20.0
        let fMax = 20_000.0
        for i in 0..<n {
            let f = fMin * pow(fMax / fMin, Double(i) / Double(n - 1))
            let db = magnitudeDB(bands: bands, freq: f)
            if db > maxPeak { maxPeak = db }
        }
        return -((maxPeak + headroomDB) * 100.0).rounded() / 100.0
    }
}

enum ZLPresetLoader {
    static func discoverPresets() -> [ZLPreset] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dirs = [
            home.appendingPathComponent("Library/ZL Audio/ZL Equalizer 2/Presets", isDirectory: true),
            home.appendingPathComponent("Library/Application Support/AudioStage/Presets/ZL_EQ2_5128", isDirectory: true)
        ]

        var seenNames = Set<String>()
        var results: [ZLPreset] = [.flat]

        for dir in dirs {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard url.pathExtension.lowercased() == "json" else { continue }
                let stem = url.deletingPathExtension().lastPathComponent
                guard seenNames.insert(stem).inserted else { continue }
                if let preset = parse(url: url) {
                    results.append(preset)
                }
            }
        }
        return results
    }

    static func parse(url: URL) -> ZLPreset? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = root["state"] as? [String: Any],
              let children = state["children"] as? [[String: Any]]
        else { return nil }

        guard let paraNode = children.first(where: { ($0["type"] as? String) == "Para" }),
              let params = paraNode["children"] as? [[String: Any]]
        else { return nil }

        var dict: [String: Double] = [:]
        for item in params {
            if let props = item["properties"] as? [String: Any],
               let key = props["id"] as? String,
               let val = props["value"] as? Double {
                dict[key] = val
            }
        }

        let preamp = dict["total_output_gain"] ?? 0.0
        var bands: [BiquadBand] = []
        for i in 0..<24 {
            let status = dict["filter_status\(i)"] ?? 0.0
            guard status >= 1.5 else { continue }
            let ftypeRaw = Int(round(dict["filter_type\(i)"] ?? 0.0))
            let kind: FilterKind
            switch ftypeRaw {
            case 1: kind = .ls
            case 3: kind = .hs
            default: kind = .pk
            }
            let freq = dict["freq\(i)"] ?? 1000.0
            let gain = dict["gain\(i)"] ?? 0.0
            let q = dict["q\(i)"] ?? 0.707
            if abs(gain) >= 0.01 {
                bands.append(BiquadBand(id: i, enabled: true, type: kind, freq: freq, gain: gain, q: q))
            }
        }

        let stem = url.deletingPathExtension().lastPathComponent
        return ZLPreset(id: url.path, name: stem, path: url.path, preampDB: preamp, bands: bands)
    }

    static func exportDelta(_ payload: DeltaExportPayload) throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent("Library/Application Support/AudioStage/Experiments/AB_Deltas", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let safeName = payload.targetBasePreset.replacingOccurrences(of: " ", with: "_")
        let filename = "Delta_\(safeName)_\(df.string(from: Date())).json"
        let url = dir.appendingPathComponent(filename)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(payload)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Exports a native ZLEqualizerPreset v1 JSON combining base + delta bands (up to 24 bands)
    /// with locked Minimum Phase, static PEQ, AGC Off, and 2.0 dB ISP anti-clipping headroom.
    static func exportMergedZLPreset(basePreset: ZLPreset, deltaBands: [BiquadBand], to url: URL) throws -> Double {
        let activeDelta = deltaBands.filter { $0.enabled && abs($0.gain) >= 0.05 }
        let combined = Array((basePreset.bands + activeDelta).prefix(24)).sorted { $0.freq < $1.freq }
        let preampDB = BiquadMath.computeSafePreampDB(bands: combined, headroomDB: 2.0)

        func param(_ id: String, _ val: Double) -> [String: Any] {
            ["type": "PARAM", "properties": ["id": id, "value": val], "children": []]
        }

        var paraChildren: [[String: Any]] = [
            param("total_filter_structure", 0.0),
            param("total_external_side", 0.0),
            param("total_bypass", 0.0),
            param("total_output_gain", preampDB),
            param("total_gain_scale", 100.0),
            param("total_auto_gain", 0.0),
            param("total_static_gain", 0.0),
            param("total_phase_flip", 0.0),
            param("total_output_stereo", 0.0),
            param("total_lookahead", 0.0)
        ]

        for i in 0..<24 {
            let s = "\(i)"
            let active = i < combined.count
            let b = active ? combined[i] : nil
            paraChildren.append(contentsOf: [
                param("filter_status\(s)", active ? 2.0 : 0.0),
                param("filter_type\(s)", b?.type.zlFilterTypeValue ?? 0.0),
                param("order\(s)", 1.0),
                param("lr_mode\(s)", 0.0),
                param("freq\(s)", b?.freq ?? 1000.0),
                param("gain\(s)", b?.gain ?? 0.0),
                param("target_gain\(s)", 0.0),
                param("q\(s)", b?.q ?? 0.707),
                param("pass_scale_on\(s)", 0.0),
                param("pass_scale_v\(s)", 100.0),
                param("dynamic_on\(s)", 0.0),
                param("dynamic_learn\(s)", 0.0),
                param("dynamic_bypass\(s)", 0.0),
                param("dynamic_relative\(s)", 0.0),
                param("side_swap\(s)", 0.0),
                param("side_link\(s)", 0.0),
                param("threshold\(s)", -40.0),
                param("knee_width\(s)", 8.0),
                param("attack\(s)", 100.0),
                param("release\(s)", 500.0),
                param("dynamic_rms_length\(s)", 0.0),
                param("dynamic_rms_mix\(s)", 50.0),
                param("dynamic_smooth\(s)", 100.0),
                param("side_filter_type\(s)", 0.0),
                param("side_order\(s)", 1.0),
                param("side_freq\(s)", 1000.0),
                param("side_q\(s)", 0.707)
            ])
        }

        let stateChildren: [[String: Any]] = [
            param("eq_max_db", 1.0),
            param("fft_pre_on", 1.0),
            param("fft_post_on", 1.0),
            param("fft_side_on", 0.0),
            param("value_display_on", 1.0),
            param("meter_display_on", 1.0)
        ]

        let root: [String: Any] = [
            "format": "ZLEqualizerPreset",
            "version": 1,
            "state": [
                "type": "ParaState",
                "properties": [:],
                "children": [
                    ["type": "Para", "properties": [:], "children": paraChildren],
                    ["type": "State", "properties": [:], "children": stateChildren]
                ]
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        try data.write(to: url, options: .atomic)
        return preampDB
    }
}
