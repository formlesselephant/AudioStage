import Accelerate
import AVFAudio
import CoreAudio
import Foundation

enum BRIRRoomTail: String, Sendable, CaseIterable {
    case dry
    case tight
    case control
    case studio
    case full

    var rawIndex: Int {
        switch self {
        case .dry: return 0
        case .tight: return 1
        case .control: return 2
        case .studio: return 3
        case .full: return 4
        }
    }

    init(rawIndex: Int) {
        switch rawIndex {
        case 0: self = .dry
        case 1: self = .tight
        case 2: self = .control
        case 3: self = .studio
        case 4: self = .full
        default: self = .control
        }
    }

    var shortTitle: String {
        switch self {
        case .dry: return "Min"
        case .tight: return "Short"
        case .control: return "Medium"
        case .studio: return "Long"
        case .full: return "Full"
        }
    }

    var menuTitle: String {
        switch self {
        case .dry: return "Min · 32 ms"
        case .tight: return "Short · 100 ms"
        case .control: return "Medium · 220 ms"
        case .studio: return "Long · 450 ms"
        case .full: return "Full · 1.0 s"
        }
    }

    /// Psychoacoustically tiered impulse duration retained on load, aligned to 32 ms dry, 336–500 ms studio/cinema, & 800–1000 ms hall BRIRs:
    /// - `dry` (32 ms): exact match for dry reference HRTF / direct sound + earliest micro-reflection.
    /// - `tight` (100 ms): compact early reflections only; punchy bass & clean externalization.
    /// - `control` (220 ms): treated mastering / control room main decay body.
    /// - `studio` (450 ms): covers -60 dB decay of studio & cinema BRIRs without tail bloat.
    /// - `full` (1.0 s): full concert hall & personal BRIR decay without truncation (short files are never zero-padded).
    var maxSeconds: Double {
        switch self {
        case .dry: return 0.032
        case .tight: return 0.100
        case .control: return 0.220
        case .studio: return 0.450
        case .full: return 1.000
        }
    }

    /// Adaptive smooth half-cosine fade-out window when actively truncating a longer BRIR.
    var truncationFadeSeconds: Double {
        min(0.015, maxSeconds * 0.25)
    }
}

enum BRIRChannelFormat: Sendable, Equatable {
    case stereo4ch
    case hesuvi7ch
    case hesuvi14ch
    case atmos714_22ch

    init?(channelCount: Int) {
        switch channelCount {
        case 4: self = .stereo4ch
        case 7: self = .hesuvi7ch
        case 14: self = .hesuvi14ch
        case 22: self = .atmos714_22ch
        default: return nil
        }
    }

    var hasCenterChannel: Bool {
        self != .stereo4ch
    }

    var hasSurroundChannels: Bool {
        self != .stereo4ch
    }

    var hasHeightChannels: Bool {
        self == .atmos714_22ch
    }

    var layoutBadge: String {
        switch self {
        case .stereo4ch: return "2.0"
        case .hesuvi7ch: return "7.1"
        case .hesuvi14ch: return "7.1"
        case .atmos714_22ch: return "7.1.4"
        }
    }
}

enum BRIRUsage: String, Sendable, Equatable {
    case music = "Music"
    case atmos = "Atmos"
}

enum BRIRCategory: String, Sendable, Equatable {
    case virtual
    case preset
    case personal
}

struct BRIRPreset: Sendable, Equatable, Identifiable {
    var id: String { filename }
    let filename: String
    let displayName: String
    let url: URL
    let channelCount: Int
    let format: BRIRChannelFormat
    let sourceSampleRate: Double
    let durationSeconds: Double
    let category: BRIRCategory

    init(
        filename: String,
        displayName: String,
        url: URL,
        channelCount: Int,
        format: BRIRChannelFormat,
        sourceSampleRate: Double,
        durationSeconds: Double,
        category: BRIRCategory = .preset
    ) {
        self.filename = filename
        self.displayName = displayName
        self.url = url
        self.channelCount = channelCount
        self.format = format
        self.sourceSampleRate = sourceSampleRate
        self.durationSeconds = durationSeconds
        self.category = category
    }

    var menuTitle: String {
        "\(displayName) · \(format.layoutBadge)"
    }
}

/// Resampled, smoothly truncated, and canonically ordered 22-channel BRIR ready for `MIMOConvolverEngine`.
///
/// Canonical speaker order (11 speakers × 2 ears = 22 channels, pairs `[speaker->L, speaker->R]`):
/// - 0: L     (ch 0, 1)
/// - 1: R     (ch 2, 3)
/// - 2: C     (ch 4, 5)
/// - 3: Ls    (ch 6, 7)
/// - 4: Rs    (ch 8, 9)
/// - 5: Rls   (ch 10, 11)
/// - 6: Rrs   (ch 12, 13)
/// - 7: Vhl   (ch 14, 15)
/// - 8: Vhr   (ch 16, 17)
/// - 9: Ltr   (ch 18, 19)
/// - 10: Rtr  (ch 20, 21)
struct PreparedBRIR: Sendable {
    let preset: BRIRPreset
    let sampleRate: Double
    let roomTail: BRIRRoomTail
    let autoLevelApplied: Bool
    let appliedAutoGainDB: Float
    /// Average sample index of the Front L/R direct-sound impulse peak at `sampleRate`,
    /// used to time-align the independent LFE channel phase-coherently with the main speakers.
    let directPeakDelaySamples: Int
    let format: BRIRChannelFormat
    /// Always 22 arrays (`11 speakers × 2 ears`). Unused speakers have empty arrays `[]`.
    let speakerIRs: [[Float]]
    /// Indicates which of the 11 speakers contain non-empty impulse responses.
    let activeSpeakers: [Bool]
    let maxIRLength: Int
    /// Signed gain of the low-passed Atmos LFE into each ear, matched to these speaker IRs.
    var lfeGain: Float = LFEChannel.fallbackGain
    var movingGain: Float? = nil
}

enum BRIRLibraryError: LocalizedError, Equatable {
    case unsupportedFormat(Int)
    case unreadableFile(String)
    case resampleFailed(String)
    case missingRequiredIRs(usage: BRIRUsage, speakers: [String])

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ch):
            return "Unsupported BRIR channel count \(ch) · expected 4, 7, 14, or 22"
        case .unreadableFile(let detail):
            return "Failed to read BRIR · \(detail)"
        case .resampleFailed(let detail):
            return "Failed to resample BRIR · \(detail)"
        case .missingRequiredIRs(let usage, let speakers):
            return "\(usage.rawValue) BRIR is missing impulse responses for: \(speakers.joined(separator: ", "))"
        }
    }
}

/// Manages custom & open-source BRIR `.wav` / `.aiff` / `.caf` files in
/// `~/Library/Application Support/AudioStage/BRIRs/`.
final class BRIRLibrary: @unchecked Sendable {
    static let supportedExtensions: Set<String> = ["wav", "aiff", "aif", "caf"]
    private static let microTaperSeconds: Double = 0.002
    private static let autoLevelMinHz: Double = 150.0
    private static let autoLevelMaxHz: Double = 6_000.0
    /// -3.5 dB nominal BRIR headroom; not a bound on coherent signal peaks.
    private static let autoLevelHeadroomLinear: Double = 0.6683439175686146

    static let personalSubdirectoryName = "Personal"
    static let virtualSubdirectoryName = "Virtual"

    let directoryURL: URL
    var personalDirectoryURL: URL {
        directoryURL.appendingPathComponent(Self.personalSubdirectoryName, isDirectory: true)
    }
    var virtualDirectoryURL: URL {
        directoryURL.appendingPathComponent(Self.virtualSubdirectoryName, isDirectory: true)
    }

    private static func category(ofFilename filename: String) -> BRIRCategory {
        if filename.hasPrefix("\(personalSubdirectoryName)/") { return .personal }
        if filename.hasPrefix("\(virtualSubdirectoryName)/") { return .virtual }
        return .preset
    }

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.directoryURL = appSupport
                .appendingPathComponent("AudioStage", isDirectory: true)
                .appendingPathComponent("BRIRs", isDirectory: true)
        }
    }

    func ensureDirectoryExists() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: personalDirectoryURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: virtualDirectoryURL, withIntermediateDirectories: true)
    }

    func scanPresets() -> [BRIRPreset] {
        ensureDirectoryExists()
        var presets: [BRIRPreset] = []

        if let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in urls {
                guard Self.supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
                if let preset = try? inspectPreset(at: url, category: .preset, relativeFilename: url.lastPathComponent) {
                    presets.append(preset)
                }
            }
        }

        if let personalURLs = try? FileManager.default.contentsOfDirectory(
            at: personalDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in personalURLs {
                guard Self.supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
                let relName = "\(Self.personalSubdirectoryName)/\(url.lastPathComponent)"
                if let preset = try? inspectPreset(at: url, category: .personal, relativeFilename: relName) {
                    presets.append(preset)
                }
            }
        }

        if let virtualURLs = try? FileManager.default.contentsOfDirectory(
            at: virtualDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in virtualURLs {
                guard Self.supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
                let relName = "\(Self.virtualSubdirectoryName)/\(url.lastPathComponent)"
                if let preset = try? inspectPreset(at: url, category: .virtual, relativeFilename: relName) {
                    presets.append(preset)
                }
            }
        }

        let order: [BRIRCategory] = [.virtual, .preset, .personal]
        presets.sort { lhs, rhs in
            if lhs.category != rhs.category {
                return order.firstIndex(of: lhs.category)! < order.firstIndex(of: rhs.category)!
            }
            if lhs.category == .virtual {
                let lr = Self.virtualSortRank(lhs.displayName)
                let rr = Self.virtualSortRank(rhs.displayName)
                if lr != rr { return lr < rr }
            } else if lhs.category != .personal {
                let lr = Self.presetSortRank(lhs.displayName)
                let rr = Self.presetSortRank(rhs.displayName)
                if lr != rr { return lr < rr }
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
        return presets
    }

    /// The virtual rooms from the closest speakers to the most distant ones.
    private static func virtualSortRank(_ displayName: String) -> Int {
        let lower = displayName.lowercased()
        return ["studio - ", "reference - ", "cinema - "].firstIndex { lower.hasPrefix($0) } ?? 3
    }

    private static func presetSortRank(_ displayName: String) -> (Int, Int) {
        let lower = displayName.lowercased()
        if lower.hasPrefix("reference - ") {
            return (0, 0)
        }
        if lower.hasPrefix("studio - ") {
            if lower == "studio - calypso" { return (1, 0) }
            if lower == "studio - bbc" { return (1, 1) }
            if lower == "studio - wdr" { return (1, 2) }
            if lower == "studio - salford" { return (1, 3) }
            return (1, 9)
        }
        if lower.hasPrefix("cinema - ") {
            if lower == "cinema - ash focus" { return (2, 0) }
            if lower == "cinema - ash hall" { return (2, 1) }
            if lower == "cinema - ash wide" { return (2, 2) }
            return (2, 9)
        }
        if lower.hasPrefix("hall - ") {
            return (3, 0)
        }
        return (4, 0)
    }

    private static let legacyFilenameMap: [String: String] = [
        "Music - Dry Reference.wav": "Reference - Dry.wav",
        "Music - Calypso Studio.wav": "Studio - Calypso.wav",
        "Atmos - BBC Reference Studio.wav": "Studio - BBC.wav",
        "Music - WDR Control Room.wav": "Studio - WDR.wav",
        "Atmos - ASH Cinema.wav": "Cinema - ASH Focus.wav",
        "Atmos - ASH Cinema Room.wav": "Cinema - ASH Hall.wav",
    ]

    static func resolvedName(_ filename: String?, exists: (String) -> Bool) -> String? {
        guard let filename, let migrated = legacyFilenameMap[filename], !exists(filename), exists(migrated)
        else { return filename }
        return migrated
    }

    func preset(forFilename filename: String?) -> BRIRPreset? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = directoryURL.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            return try? inspectPreset(at: url, category: Self.category(ofFilename: filename), relativeFilename: filename)
        }
        if let migrated = Self.legacyFilenameMap[filename] {
            let migratedURL = directoryURL.appendingPathComponent(migrated)
            if FileManager.default.fileExists(atPath: migratedURL.path) {
                return try? inspectPreset(at: migratedURL, category: .preset, relativeFilename: migrated)
            }
        }
        return nil
    }

    /// Validates a BRIR audio file and copies it into `~/Library/Application Support/AudioStage/BRIRs/Personal/`.
    func importBRIR(from sourceURL: URL) throws -> BRIRPreset {
        ensureDirectoryExists()
        _ = try inspectPreset(at: sourceURL)

        let destinationURL = personalDirectoryURL.appendingPathComponent(sourceURL.lastPathComponent)
        if sourceURL.standardizedFileURL != destinationURL.standardizedFileURL {
            let fm = FileManager.default
            let staged = personalDirectoryURL.appendingPathComponent(".\(UUID().uuidString).\(sourceURL.pathExtension)")
            // Copy the contents, not a symlink. Publish exclusively on the same filesystem:
            // a concurrent import or an existing (even dangling) link must never be overwritten.
            try fm.copyItem(at: sourceURL.resolvingSymlinksInPath(), to: staged)
            defer { try? fm.removeItem(at: staged) }
            _ = try inspectPreset(at: staged)
            try fm.linkItem(at: staged, to: destinationURL)
        }
        let relName = "\(Self.personalSubdirectoryName)/\(destinationURL.lastPathComponent)"
        return try inspectPreset(at: destinationURL, category: .personal, relativeFilename: relName)
    }

    func inspectPreset(
        at url: URL,
        category: BRIRCategory = .preset,
        relativeFilename: String? = nil
    ) throws -> BRIRPreset {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw BRIRLibraryError.unreadableFile(error.localizedDescription)
        }

        let fileFormat = file.fileFormat
        let channelCount = Int(fileFormat.channelCount)
        guard let format = BRIRChannelFormat(channelCount: channelCount) else {
            throw BRIRLibraryError.unsupportedFormat(channelCount)
        }

        let sr = max(8_000.0, fileFormat.sampleRate)
        let duration = Double(file.length) / sr
        let baseName = url.deletingPathExtension().lastPathComponent
        let cleanName = baseName.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)

        return BRIRPreset(
            filename: relativeFilename ?? url.lastPathComponent,
            displayName: cleanName.isEmpty ? baseName : cleanName,
            url: url,
            channelCount: channelCount,
            format: format,
            sourceSampleRate: sr,
            durationSeconds: duration,
            category: category
        )
    }

    /// Loads a BRIR file from disk, remaps channels to canonical 22ch Atmos 7.1.4 order,
    /// resamples via `AVAudioConverter (.max)` with exact `inRate / outRate` impulse integral gain preservation,
    /// applies smooth half-cosine truncation per `roomTail`, and optionally applies a single global pink-noise
    /// loudness scalar (`autoLevel`) targeting dry stereo power minus 3.5 dB headroom (no EQ/ILD change).
    /// Pass a usage to require the speakers that its renderer needs. `nil` retains the legacy any-speaker check.
    func loadAndPrepare(
        preset: BRIRPreset,
        targetSampleRate: Double,
        roomTail: BRIRRoomTail,
        autoLevel: Bool = true,
        usage: BRIRUsage? = nil
    ) throws -> PreparedBRIR {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: preset.url)
        } catch {
            throw BRIRLibraryError.unreadableFile(error.localizedDescription)
        }

        let sourceSR = max(8_000.0, file.fileFormat.sampleRate)
        let chCount = Int(file.fileFormat.channelCount)
        guard let format = BRIRChannelFormat(channelCount: chCount) else {
            throw BRIRLibraryError.unsupportedFormat(chCount)
        }

        // Read up to `roomTail.maxSeconds + 0.05` seconds (avoid decoding huge trailing silence).
        let maxReadFrames = min(
            Int(file.length),
            max(64, Int(ceil((roomTail.maxSeconds + 0.05) * sourceSR)))
        )
        guard maxReadFrames > 0 else {
            throw BRIRLibraryError.unreadableFile("Empty audio file")
        }

        let readFormat: AVAudioFormat
        if chCount <= 2 {
            guard let fmt = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sourceSR,
                channels: AVAudioChannelCount(chCount),
                interleaved: false
            ) else {
                throw BRIRLibraryError.unreadableFile("Unable to create PCM format")
            }
            readFormat = fmt
        } else {
            let layoutTag = kAudioChannelLayoutTag_DiscreteInOrder | UInt32(chCount)
            guard let layout = AVAudioChannelLayout(layoutTag: layoutTag) else {
                throw BRIRLibraryError.unreadableFile("Unable to create discrete channel layout")
            }
            readFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sourceSR,
                interleaved: false,
                channelLayout: layout
            )
        }

        guard let pcmBuffer = AVAudioPCMBuffer(
            pcmFormat: readFormat,
            frameCapacity: AVAudioFrameCount(maxReadFrames)
        ) else {
            throw BRIRLibraryError.unreadableFile("Unable to allocate PCM buffer")
        }

        do {
            try file.read(into: pcmBuffer, frameCount: AVAudioFrameCount(maxReadFrames))
        } catch {
            throw BRIRLibraryError.unreadableFile(error.localizedDescription)
        }

        let framesRead = Int(pcmBuffer.frameLength)
        guard framesRead > 0, let floatData = pcmBuffer.floatChannelData else {
            throw BRIRLibraryError.unreadableFile("No sample data read")
        }

        var rawChannels: [[Float]] = []
        rawChannels.reserveCapacity(chCount)
        for ch in 0..<chCount {
            let ptr = floatData[ch]
            var arr = [Float](repeating: 0, count: framesRead)
            for i in 0..<framesRead {
                let v = ptr[i]
                arr[i] = v.isFinite ? v : 0.0
            }
            rawChannels.append(arr)
        }

        return try Self.prepareDecodedChannels(rawChannels, preset: preset, format: format,
            sourceSampleRate: sourceSR, targetSampleRate: targetSampleRate,
            roomTail: roomTail, autoLevel: autoLevel, usage: usage)
    }

    /// Prepares finite decoded PCM whose channel count and order match `format`.
    static func prepareDecodedChannels(
        _ rawChannels: [[Float]],
        preset: BRIRPreset,
        format: BRIRChannelFormat,
        sourceSampleRate: Double,
        targetSampleRate: Double,
        roomTail: BRIRRoomTail,
        autoLevel: Bool,
        usage: BRIRUsage?
    ) throws -> PreparedBRIR {
        let canonicalRaw = Self.remapToCanonical22(rawChannels: rawChannels, format: format)

        let targetSR = max(8_000.0, targetSampleRate)
        let maxTargetFrames = max(64, Int((roomTail.maxSeconds * targetSR).rounded()))
        let truncationFadeFrames = max(16, Int((roomTail.truncationFadeSeconds * targetSR).rounded()))
        let microTaperFrames = max(8, Int((Self.microTaperSeconds * targetSR).rounded()))

        var preparedChannels = [[Float]](repeating: [], count: 22)
        var activeSpeakers = [Bool](repeating: false, count: 11)
        var maxLen = 0

        for speaker in 0..<11 {
            let srcL = canonicalRaw[speaker * 2]
            let srcR = canonicalRaw[speaker * 2 + 1]
            if srcL.isEmpty && srcR.isEmpty {
                continue
            }

            let resampledL = try Self.resampleAndTrim(
                srcL,
                from: sourceSampleRate,
                to: targetSR,
                maxFrames: maxTargetFrames,
                fadeOutFrames: truncationFadeFrames,
                microTaperFrames: microTaperFrames
            )
            let resampledR = try Self.resampleAndTrim(
                srcR,
                from: sourceSampleRate,
                to: targetSR,
                maxFrames: maxTargetFrames,
                fadeOutFrames: truncationFadeFrames,
                microTaperFrames: microTaperFrames
            )

            let hasEnergy = resampledL.contains(where: { abs($0) > 1e-8 })
                || resampledR.contains(where: { abs($0) > 1e-8 })
            if hasEnergy {
                preparedChannels[speaker * 2] = resampledL
                preparedChannels[speaker * 2 + 1] = resampledR
                activeSpeakers[speaker] = true
                maxLen = max(maxLen, resampledL.count, resampledR.count)
            }
        }

        if let usage {
            try Self.validateRequiredIRs(format: format, activeSpeakers: activeSpeakers, usage: usage)
        }
        guard maxLen > 0 else {
            throw BRIRLibraryError.unreadableFile("BRIR contains only silence")
        }

        // Load-time global Center 0° calibration (zero RT CPU cost, preserves >15 ms late reverb decorrelation):
        // aligns C->L/C->R direct ITD/ILD to 0° and phase/polarity-aligns C to (FL+FR) for both Stereo Center Focus & Atmos 7.1.4.
        if activeSpeakers[0] && activeSpeakers[1] && activeSpeakers[2] {
            let calibrated = Self.calibrateCenterChannel(
                flToL: preparedChannels[0],
                flToR: preparedChannels[1],
                frToL: preparedChannels[2],
                frToR: preparedChannels[3],
                cToL: preparedChannels[4],
                cToR: preparedChannels[5],
                sampleRate: targetSR
            )
            preparedChannels[4] = calibrated.cToL
            preparedChannels[5] = calibrated.cToR
        }

        var movingGain = format == .atmos714_22ch ? MovingRoom.gain(preset.url) : nil
        var appliedGainDB: Float = 0.0
        if autoLevel {
            let scalar = Self.computeFrontBroadbandAutoLevelGain(
                flToL: preparedChannels[0],
                flToR: preparedChannels[1],
                frToL: preparedChannels[2],
                frToR: preparedChannels[3],
                sampleRate: targetSR
            )
            if abs(scalar - 1.0) > 1e-4 {
                var g = scalar
                for i in 0..<22 where !preparedChannels[i].isEmpty {
                    let count = preparedChannels[i].count
                    preparedChannels[i].withUnsafeMutableBufferPointer { buf in
                        if let base = buf.baseAddress {
                            vDSP_vsmul(base, 1, &g, base, 1, vDSP_Length(count))
                        }
                    }
                }
                appliedGainDB = 20.0 * log10f(scalar)
                movingGain = movingGain.map { $0 * scalar }
            }
        }

        let directPeakDelaySamples = Self.detectFrontDirectPeakDelay(
            flToL: preparedChannels[0],
            frToR: preparedChannels[3]
        )

        // The engine keeps a full partition of headroom beyond the arrival; match its delay.
        let lfeGain = LFEChannel.gain(speakerIRs: preparedChannels, activeSpeakers: activeSpeakers,
            sampleRate: targetSR, delaySamples: min(max(0, directPeakDelaySamples), max(0, maxLen - 1)))

        return PreparedBRIR(
            preset: preset,
            sampleRate: targetSR,
            roomTail: roomTail,
            autoLevelApplied: autoLevel,
            appliedAutoGainDB: appliedGainDB,
            directPeakDelaySamples: directPeakDelaySamples,
            format: format,
            speakerIRs: preparedChannels,
            activeSpeakers: activeSpeakers,
            maxIRLength: maxLen,
            lfeGain: lfeGain,
            movingGain: movingGain
        )
    }

    /// Validates the post-trim activity mask used by the convolver. Either ear can activate a speaker.
    /// Reuse this check when sharing a prepared BRIR between usages without decoding it again.
    static func validateRequiredIRs(format: BRIRChannelFormat, activeSpeakers: [Bool], usage: BRIRUsage) throws {
        let requiredCount: Int
        switch (usage, format) {
        case (.music, _), (.atmos, .stereo4ch):
            // Music gates optional speakers on activity; 4ch Atmos folds into L/R.
            requiredCount = 2
        case (.atmos, .hesuvi7ch), (.atmos, .hesuvi14ch):
            // These Atmos layouts fold heights into the horizontal bed.
            requiredCount = 7
        case (.atmos, .atmos714_22ch):
            requiredCount = 11
        }
        // See PreparedBRIR's canonical order. LFE is rendered separately and has no IR pair.
        let names = ["L", "R", "C", "Ls", "Rs", "Rls", "Rrs", "Vhl", "Vhr", "Ltr", "Rtr"]
        let missing: [String] = names.prefix(requiredCount).enumerated().compactMap { index, name in
            index < activeSpeakers.count && activeSpeakers[index] ? nil : name
        }
        if !missing.isEmpty {
            throw BRIRLibraryError.missingRequiredIRs(usage: usage, speakers: missing)
        }
    }

    /// Detects the average sample index of the Front L->L and R->R direct-sound main peak
    /// so independent LFE processing arrives phase-aligned with the convolved main speakers.
    static func detectFrontDirectPeakDelay(flToL: [Float], frToR: [Float]) -> Int {
        func peakIndex(of ir: [Float]) -> Int? {
            guard !ir.isEmpty else { return nil }
            var bestIdx = 0
            var bestVal: Float = 0
            for i in 0..<ir.count {
                let a = abs(ir[i])
                if a > bestVal {
                    bestVal = a
                    bestIdx = i
                }
            }
            return bestVal > 1e-8 ? bestIdx : nil
        }

        switch (peakIndex(of: flToL), peakIndex(of: frToR)) {
        case (let l?, let r?):
            return (l + r) / 2
        case (let l?, nil):
            return l
        case (nil, let r?):
            return r
        case (nil, nil):
            return 0
        }
    }

    // MARK: - Center Channel 0° Direct-Sound Symmetrization & FL/FR Phase Alignment

    /// Calibrates the 0° Center speaker IR pair (`cToL`, `cToR`) at load time (zero RT cost):
    /// 1. Aligns `cToL` and `cToR` direct-sound ITD (`200–1500 Hz`) to `0 µs`.
    /// 2. Symmetrizes early sound with a 5 ms transition, retaining separate late reflections.
    /// 3. Estimates the common shift and polarity relative to the front phantom center.
    /// If either estimate or any transform fails, keep the original pair.
    static func calibrateCenterChannel(
        flToL: [Float],
        flToR: [Float],
        frToL: [Float],
        frToR: [Float],
        cToL: [Float],
        cToR: [Float],
        sampleRate: Double
    ) -> (cToL: [Float], cToR: [Float]) {
        let sr = max(8_000.0, sampleRate)
        guard min(cToL.count, cToR.count) >= 64, sr <= 768_000 else { return (cToL, cToR) }
        // Only a substantial arrival at sample zero needs negative-time workspace
        // between the two shifts. Tiny SRC pre-ringing must not move the analysis window.
        let first = max(abs(cToL[0]), abs(cToR[0]))
        let peak = max(abs(cToL[indexOfAbsMax(cToL)]), abs(cToR[indexOfAbsMax(cToR)]))
        let pad = first > max(1e-8, 0.05 * peak) ? Int(sr * 0.002) : 0
        func padded(_ x: [Float]) -> [Float] {
            pad == 0 ? x : [Float](repeating: 0, count: pad) + x
        }
        guard let (l, r) = alignedCenter(flToL: padded(flToL), flToR: padded(flToR),
            frToL: padded(frToL), frToR: padded(frToR), cToL: padded(cToL), cToR: padded(cToR),
            sampleRate: sr) else { return (cToL, cToR) }
        return pad == 0 ? (l, r) : (Array(l.dropFirst(pad)), Array(r.dropFirst(pad)))
    }

    private static func alignedCenter(
        flToL: [Float], flToR: [Float], frToL: [Float], frToR: [Float],
        cToL: [Float], cToR: [Float], sampleRate sr: Double
    ) -> ([Float], [Float])? {
        let count = min(cToL.count, cToR.count)
        let directPeakL = indexOfAbsMax(cToL)
        let directPeakR = indexOfAbsMax(cToR)
        let directPeak = (directPeakL + directPeakR) / 2

        // 1. Align C->L and C->R to 0 µs ITD in 200–1500 Hz (clamped to ±1.5 ms).
        guard let (lagLR, _) = crossCorrelationLagAndPolarity(
            ref: cToL,
            target: cToR,
            sampleRate: sr,
            allowPolarityFlip: false
        ), let cLAligned = fractionalShiftFFT(cToL, shiftSamples: -0.5 * lagLR),
           let cRAligned = fractionalShiftFFT(cToR, shiftSamples: 0.5 * lagLR) else { return nil }

        // 2. Direct-sound symmetrization (0..10 ms + 5 ms cosine fade), keeping >15 ms late tail intact.
        let endDirect = min(count, directPeak + Int((0.010 * sr).rounded()))
        let endXfade = min(count, endDirect + Int((0.005 * sr).rounded()))
        var cLSym = cLAligned
        var cRSym = cRAligned
        for i in 0..<endXfade {
            let w: Float
            if i < endDirect {
                w = 1.0
            } else {
                let denom = max(1, endXfade - endDirect)
                let t = Float(i - endDirect) / Float(denom)
                w = 0.5 * (1.0 + cosf(.pi * t))
            }
            let mono = 0.5 * (cLAligned[i] + cRAligned[i])
            cLSym[i] = w * mono + (1.0 - w) * cLAligned[i]
            cRSym[i] = w * mono + (1.0 - w) * cRAligned[i]
        }

        // 3. Phase & polarity align C to (FL + FR) phantom direct arrival in 200–1500 Hz.
        let phLen = min(count, flToL.count, flToR.count, frToL.count, frToR.count)
        guard phLen >= 64 else { return nil }
        var phantom = [Float](repeating: 0, count: phLen)
        var cMono = [Float](repeating: 0, count: phLen)
        for i in 0..<phLen {
            phantom[i] = 0.5 * ((flToL[i] + frToL[i]) + (flToR[i] + frToR[i]))
            cMono[i] = 0.5 * (cLSym[i] + cRSym[i])
        }

        guard let (cShift, polarity) = crossCorrelationLagAndPolarity(
            ref: phantom,
            target: cMono,
            sampleRate: sr,
            allowPolarityFlip: true
        ), var cLOut = fractionalShiftFFT(cLSym, shiftSamples: cShift),
           var cROut = fractionalShiftFFT(cRSym, shiftSamples: cShift) else { return nil }
        if polarity < 0.0 {
            for i in 0..<cLOut.count { cLOut[i] = -cLOut[i] }
            for i in 0..<cROut.count { cROut[i] = -cROut[i] }
        }
        return (cLOut, cROut)
    }

    private static func indexOfAbsMax(_ x: [Float]) -> Int {
        var bestIdx = 0
        var bestVal: Float = 0.0
        for i in 0..<x.count {
            let a = abs(x[i])
            if a > bestVal {
                bestVal = a
                bestIdx = i
            }
        }
        return bestIdx
    }

    /// Computes fractional sample lag (positive => shift `target` right/later to align with `ref`)
    /// and optional polarity over 200–1500 Hz in a shared arrival window (8x oversampled).
    private static func crossCorrelationLagAndPolarity(
        ref: [Float],
        target: [Float],
        sampleRate: Double,
        allowPolarityFlip: Bool
    ) -> (lagSamples: Double, polarity: Float)? {
        let baseFFT = 4096
        let winLen = min(baseFFT, ref.count, target.count, Int((0.015 * sampleRate).rounded()))
        let bound = Int((0.0015 * sampleRate).rounded())
        func onset(_ x: [Float]) -> Int? {
            let peak = abs(x[indexOfAbsMax(x)])
            guard peak > 1e-8 else { return nil }
            return x.firstIndex { abs($0) >= 0.05 * peak }
        }
        guard let a = onset(ref), let b = onset(target), abs(a - b) <= bound else { return nil }
        // Move both windows together if either arrival risks being cut off.
        let offset = max(a, b) + bound >= winLen ? max(0, min(a, b) - 2 * bound) : 0
        guard max(a, b) < offset + winLen else { return nil }
        let halfBase = baseFFT / 2
        let osFactor = 8
        let osFFT = baseFFT * osFactor
        let halfOS = osFFT / 2

        guard let fwd = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(baseFFT), .FORWARD) else { return nil }
        defer { vDSP_DFT_DestroySetup(fwd) }
        guard let inv = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(osFFT), .INVERSE) else { return nil }
        defer { vDSP_DFT_DestroySetup(inv) }

        func forwardSpectrum(_ src: [Float]) -> ([Float], [Float]) {
            var time = [Float](repeating: 0, count: baseFFT)
            for i in 0..<min(winLen, src.count - offset) { time[i] = src[offset + i] }
            var inRe = [Float](repeating: 0, count: halfBase)
            var inIm = [Float](repeating: 0, count: halfBase)
            var outRe = [Float](repeating: 0, count: halfBase)
            var outIm = [Float](repeating: 0, count: halfBase)
            time.withUnsafeMutableBufferPointer { tBuf in
                inRe.withUnsafeMutableBufferPointer { rBuf in
                    inIm.withUnsafeMutableBufferPointer { iBuf in
                        tBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfBase) { cPtr in
                            var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfBase))
                        }
                    }
                }
            }
            vDSP_DFT_Execute(fwd, &inRe, &inIm, &outRe, &outIm)
            return (outRe, outIm)
        }

        let (rRe, rIm) = forwardSpectrum(ref)
        let (tRe, tIm) = forwardSpectrum(target)

        let minBin = max(1, Int(floor(200.0 * Double(baseFFT) / sampleRate)))
        let maxBin = min(halfBase - 1, Int(ceil(1500.0 * Double(baseFFT) / sampleRate)))
        guard minBin <= maxBin else { return nil }

        var csRe = [Float](repeating: 0, count: halfOS)
        var csIm = [Float](repeating: 0, count: halfOS)
        for k in minBin...maxBin {
            // R * conj(T)
            csRe[k] = rRe[k] * tRe[k] + rIm[k] * tIm[k]
            csIm[k] = rIm[k] * tRe[k] - rRe[k] * tIm[k]
        }

        var invRe = [Float](repeating: 0, count: halfOS)
        var invIm = [Float](repeating: 0, count: halfOS)
        vDSP_DFT_Execute(inv, &csRe, &csIm, &invRe, &invIm)

        var xc = [Float](repeating: 0, count: osFFT)
        xc.withUnsafeMutableBufferPointer { tBuf in
            invRe.withUnsafeMutableBufferPointer { rBuf in
                invIm.withUnsafeMutableBufferPointer { iBuf in
                    tBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfOS) { cPtr in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        vDSP_ztoc(&split, 1, cPtr, 2, vDSP_Length(halfOS))
                    }
                }
            }
        }

        let maxLagOS = min(osFFT / 2 - 1, max(1, Int((0.0015 * sampleRate * Double(osFactor)).rounded())))
        var bestLagOS = 0
        var bestVal: Float = allowPolarityFlip ? -1.0 : -Float.greatestFiniteMagnitude
        var bestSigned: Float = 0.0

        for lag in (-maxLagOS)...maxLagOS {
            let idx = (lag >= 0) ? lag : (osFFT + lag)
            let v = xc[idx]
            let score = allowPolarityFlip ? abs(v) : v
            if score > bestVal {
                bestVal = score
                bestLagOS = lag
                bestSigned = v
            }
        }

        // An empty correlation otherwise wins at the first (most negative) lag.
        guard bestVal.isFinite, bestVal > 0, abs(bestLagOS) < maxLagOS else { return nil }
        let polarity: Float = (allowPolarityFlip && bestSigned < 0.0) ? -1.0 : 1.0
        return (Double(bestLagOS) / Double(osFactor), polarity)
    }

    /// Fractional-sample time shift via FFT linear phase rotation (positive `shiftSamples` delays signal).
    private static func fractionalShiftFFT(_ signal: [Float], shiftSamples: Double) -> [Float]? {
        guard !signal.isEmpty, abs(shiftSamples) >= 1e-4 else { return signal }
        let n = signal.count
        // An integral shift is exactly a zero-filled copy. This also avoids leaving
        // the packed Nyquist bin unchanged for odd displacements.
        if shiftSamples == shiftSamples.rounded() {
            let shift = Int(shiftSamples)
            var output = [Float](repeating: 0, count: n)
            guard abs(shift) < n else { return output }
            for i in max(0, -shift)..<min(n, n - shift) { output[i + shift] = signal[i] }
            return output
        }
        // Reserve space for the entire shift plus a guard for fractional interpolation.
        let required = n + Int(ceil(abs(shiftSamples))) + 128
        guard required <= 1_048_576 else { return nil }
        var fftSize = 64
        while fftSize < required { fftSize <<= 1 }
        guard let fwd = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(fftSize), .FORWARD) else { return nil }
        defer { vDSP_DFT_DestroySetup(fwd) }
        guard let inv = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(fftSize), .INVERSE) else { return nil }
        defer { vDSP_DFT_DestroySetup(inv) }

        let half = fftSize / 2
        var time = [Float](repeating: 0, count: fftSize)
        for i in 0..<n { time[i] = signal[i] }

        var inRe = [Float](repeating: 0, count: half)
        var inIm = [Float](repeating: 0, count: half)
        var specRe = [Float](repeating: 0, count: half)
        var specIm = [Float](repeating: 0, count: half)

        time.withUnsafeMutableBufferPointer { tBuf in
            inRe.withUnsafeMutableBufferPointer { rBuf in
                inIm.withUnsafeMutableBufferPointer { iBuf in
                    tBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cPtr in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(half))
                    }
                }
            }
        }
        vDSP_DFT_Execute(fwd, &inRe, &inIm, &specRe, &specIm)

        let twoPiOverN = -2.0 * Double.pi * shiftSamples / Double(fftSize)
        for k in 1..<half {
            let angle = twoPiOverN * Double(k)
            let c = Float(cos(angle))
            let s = Float(sin(angle))
            let re = specRe[k]
            let im = specIm[k]
            specRe[k] = re * c - im * s
            specIm[k] = re * s + im * c
        }

        var outRe = [Float](repeating: 0, count: half)
        var outIm = [Float](repeating: 0, count: half)
        vDSP_DFT_Execute(inv, &specRe, &specIm, &outRe, &outIm)

        time.withUnsafeMutableBufferPointer { tBuf in
            outRe.withUnsafeMutableBufferPointer { rBuf in
                outIm.withUnsafeMutableBufferPointer { iBuf in
                    tBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cPtr in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        vDSP_ztoc(&split, 1, cPtr, 2, vDSP_Length(half))
                    }
                }
            }
        }

        let scale = Float(1.0 / (2.0 * Double(fftSize)))
        var result = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let v = time[i] * scale
            guard v.isFinite else { return nil }
            result[i] = v
        }
        return result
    }

    // MARK: - Global Pink-Noise Broadband Auto-Level (Zero EQ, Zero Channel-Ratio Change)

    /// Computes a single global scalar gain so that Front `FL + FR` uncorrelated pink-noise power across
    /// `150 Hz – 6 kHz` targets dry stereo power with −3.5 dB headroom, subject to gain limits.
    /// Strictly preserves relative channel levels, interaural level differences (ILD), ITD, and frequency response.
    static func computeFrontBroadbandAutoLevelGain(
        flToL: [Float],
        flToR: [Float],
        frToL: [Float],
        frToR: [Float],
        sampleRate: Double
    ) -> Float {
        let frontIRs = [flToL, flToR, frToL, frToR]
        let maxLen = frontIRs.map(\.count).max() ?? 0
        guard maxLen > 0 else { return 1.0 }

        var fftSize = 1024
        // Cover the full selected tail (up to one second), not just its first 65,536 frames.
        guard maxLen <= 1_048_576 else { return 1.0 }
        while fftSize < maxLen {
            fftSize <<= 1
        }
        let halfFFT = fftSize / 2
        guard let dft = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(fftSize), .FORWARD) else {
            return 1.0
        }
        defer { vDSP_DFT_DestroySetup(dft) }

        var timeBuf = [Float](repeating: 0, count: fftSize)
        var inRe = [Float](repeating: 0, count: halfFFT)
        var inIm = [Float](repeating: 0, count: halfFFT)
        var outRe = [Float](repeating: 0, count: halfFFT)
        var outIm = [Float](repeating: 0, count: halfFFT)
        var sumMagSq = [Double](repeating: 0, count: halfFFT)

        let minBin = max(1, Int(floor(autoLevelMinHz * Double(fftSize) / sampleRate)))
        let maxBin = min(halfFFT - 1, Int(ceil(autoLevelMaxHz * Double(fftSize) / sampleRate)))
        guard minBin <= maxBin else { return 1.0 }

        for ir in frontIRs where !ir.isEmpty {
            let copyCount = min(ir.count, fftSize)
            for i in 0..<copyCount { timeBuf[i] = ir[i] }
            if copyCount < fftSize {
                for i in copyCount..<fftSize { timeBuf[i] = 0.0 }
            }

            timeBuf.withUnsafeMutableBufferPointer { tBuf in
                inRe.withUnsafeMutableBufferPointer { reBuf in
                    inIm.withUnsafeMutableBufferPointer { imBuf in
                        tBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { cPtr in
                            var split = DSPSplitComplex(realp: reBuf.baseAddress!, imagp: imBuf.baseAddress!)
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfFFT))
                        }
                    }
                }
            }

            vDSP_DFT_Execute(dft, &inRe, &inIm, &outRe, &outIm)

            // vDSP_DFT_zrop forward scales by 2 -> divide power by 4 to match true unitary DFT |H(f)|^2.
            for k in minBin...maxBin {
                let re = Double(outRe[k])
                let im = Double(outIm[k])
                sumMagSq[k] += 0.25 * (re * re + im * im)
            }
        }

        // Pink-noise (1/f) equal-energy-per-octave weighting across 150 Hz .. 6 kHz, averaged across 2 ears.
        var weightedPower = 0.0
        var totalWeight = 0.0
        for k in minBin...maxBin {
            let weight = 1.0 / Double(k)
            weightedPower += weight * (0.5 * sumMagSq[k])
            totalWeight += weight
        }

        guard totalWeight > 0, weightedPower > 1e-12 else { return 1.0 }
        let avgFrontPower = weightedPower / totalWeight
        let gain = Float(Self.autoLevelHeadroomLinear / sqrt(avgFrontPower))
        // Safe clamp (-20 dB .. +12 dB)
        return max(0.1, min(4.0, gain))
    }

    // MARK: - Canonical Remapping & High-Precision Resampling

    /// Maps `4ch`, `7ch` (HeSuVi symmetric), `14ch` (HeSuVi/Impulcifer/SADIE II standard), or `22ch` (`7.1.4`)
    /// into AudioStage's canonical 22-channel layout `[speaker * 2 + ear]` (`0=L, 1=R`).
    static func remapToCanonical22(rawChannels: [[Float]], format: BRIRChannelFormat) -> [[Float]] {
        var out = [[Float]](repeating: [], count: 22)

        switch format {
        case .stereo4ch:
            out[0] = rawChannels[0]; out[1] = rawChannels[1]   // L
            out[2] = rawChannels[2]; out[3] = rawChannels[3]   // R

        case .hesuvi7ch:
            out[0] = rawChannels[0]; out[1] = rawChannels[1]   // L
            out[2] = rawChannels[1]; out[3] = rawChannels[0]   // R (mirrored)
            out[4] = rawChannels[6]; out[5] = rawChannels[6]   // C (mirrored)
            out[6] = rawChannels[2]; out[7] = rawChannels[3]   // Ls
            out[8] = rawChannels[3]; out[9] = rawChannels[2]   // Rs (mirrored)
            out[10] = rawChannels[4]; out[11] = rawChannels[5] // Rls
            out[12] = rawChannels[5]; out[13] = rawChannels[4] // Rrs (mirrored)

        case .hesuvi14ch:
            out[0] = rawChannels[0];  out[1] = rawChannels[1]   // L   (FL->L, FL->R)
            out[2] = rawChannels[8];  out[3] = rawChannels[7]   // R   (FR->L, FR->R)
            out[4] = rawChannels[6];  out[5] = rawChannels[13]  // C   (FC->L, FC->R)
            out[6] = rawChannels[2];  out[7] = rawChannels[3]   // Ls  (SL->L, SL->R)
            out[8] = rawChannels[10]; out[9] = rawChannels[9]   // Rs  (SR->L, SR->R)
            out[10] = rawChannels[4]; out[11] = rawChannels[5]  // Rls (BL->L, BL->R)
            out[12] = rawChannels[12]; out[13] = rawChannels[11] // Rrs (BR->L, BR->R)

        case .atmos714_22ch:
            for i in 0..<22 {
                out[i] = rawChannels[i]
            }
        }

        return out
    }

    static func resampleAndTrim(
        _ samples: [Float],
        from inRate: Double,
        to outRate: Double,
        maxFrames: Int,
        fadeOutFrames: Int,
        microTaperFrames: Int = 96
    ) throws -> [Float] {
        guard !samples.isEmpty else { return [] }

        var output: [Float]
        if abs(inRate - outRate) < 0.5 {
            output = samples
        } else {
            guard let inFmt = AVAudioFormat(standardFormatWithSampleRate: inRate, channels: 1),
                  let outFmt = AVAudioFormat(standardFormatWithSampleRate: outRate, channels: 1),
                  let converter = AVAudioConverter(from: inFmt, to: outFmt),
                  let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: AVAudioFrameCount(samples.count))
            else {
                throw BRIRLibraryError.resampleFailed("Unable to initialize AVAudioConverter")
            }

            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            inBuf.frameLength = AVAudioFrameCount(samples.count)
            inBuf.floatChannelData![0].update(from: samples, count: samples.count)

            let chunkCap = max(512, min(4096, Int(ceil(Double(samples.count) * outRate / inRate)) + 128))
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(chunkCap)) else {
                throw BRIRLibraryError.resampleFailed("Unable to allocate resample output buffer")
            }

            // Multiply by inRate / outRate so the discrete impulse integral (convolution gain) is 100% invariant.
            let gainScale = Float(inRate / outRate)
            let estTotal = Int(ceil(Double(samples.count) * outRate / inRate)) + 128
            let hardCap = max(maxFrames + 256, estTotal + 256)
            output = []
            output.reserveCapacity(min(estTotal, hardCap))

            var provided = false
            while output.count < hardCap {
                outBuf.frameLength = 0
                var convError: NSError?
                let status = converter.convert(to: outBuf, error: &convError) { _, outStatus in
                    if provided {
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    provided = true
                    outStatus.pointee = .haveData
                    return inBuf
                }

                if let convError {
                    throw BRIRLibraryError.resampleFailed(convError.localizedDescription)
                }

                let count = Int(outBuf.frameLength)
                if count > 0, let dstPtr = outBuf.floatChannelData?[0] {
                    for i in 0..<count {
                        let v = dstPtr[i] * gainScale
                        output.append(v.isFinite ? v : 0.0)
                    }
                }

                if status == .endOfStream || status == .error || count == 0 {
                    break
                }
            }

            guard !output.isEmpty else {
                throw BRIRLibraryError.resampleFailed("Resampler produced 0 frames")
            }
        }

        if output.count > maxFrames {
            output = Array(output.prefix(maxFrames))
            let fadeLen = min(fadeOutFrames, output.count / 2)
            if fadeLen > 1 {
                let start = output.count - fadeLen
                for i in 0..<fadeLen {
                    let t = Float(i) / Float(fadeLen - 1)
                    let window = 0.5 * (1.0 + cosf(.pi * t))
                    output[start + i] *= window
                }
            }
        } else if output.count > 4 {
            // File already fits inside the chosen Room Tail tier: apply only a gentle 2 ms end taper
            // so curated 32 ms / 300 ms BRIR envelopes remain 99%+ intact with zero endpoint click.
            let taperLen = min(microTaperFrames, output.count / 8)
            if taperLen > 1 {
                let start = output.count - taperLen
                for i in 0..<taperLen {
                    let t = Float(i) / Float(taperLen - 1)
                    let window = 0.5 * (1.0 + cosf(.pi * t))
                    output[start + i] *= window
                }
            }
        }

        return output
    }
}
