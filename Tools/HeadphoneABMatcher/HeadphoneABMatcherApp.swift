import AppKit
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

// AudioStage coral-red accent (#FA233B)
private let brandCoral = Color(red: 0.980, green: 0.137, blue: 0.231)

enum DeltaBandProfile: String, CaseIterable, Identifiable {
    case precise15 = "15 段精准"
    case quick10 = "10 段快速"

    var id: String { rawValue }
}

@MainActor
final class ABMatcherModel: ObservableObject {
    @Published var devices: [OutputDeviceInfo] = []
    @Published var presets: [ZLPreset] = []

    @Published var deviceA: AudioDeviceID = 0
    @Published var deviceB: AudioDeviceID = 0
    @Published var presetA: ZLPreset = .flat
    @Published var presetB: ZLPreset = .flat

    @Published var earRouteA: EarRoute = .left
    @Published var earRouteB: EarRoute = .right
    @Published var levelTrimA: Double = 0.0
    @Published var levelTrimB: Double = 0.0
    @Published var delayA: Double = 0.0
    @Published var delayB: Double = 0.0

    @Published var isRunning = false
    @Published var masterVolumeDB: Double = -12.0
    @Published var playbackMode: PlaybackMode = .simultaneous
    @Published var signalMode: SignalMode = .narrowband
    @Published var manualSineLog: Double = log2(1000.0)
    @Published var loadedFileName: String = "未加载音频"
    @Published var audioDurationSec: Double = 0.0
    @Published var loopStartSec: Double = 0.0
    @Published var loopEndSec: Double = 0.0
    @Published var liveAudioSec: Double = 0.0
    @Published var waveformPeaks: [Float] = []
    var isScrubbingAudio: Bool = false

    @Published var bandProfile: DeltaBandProfile = .precise15
    @Published var selectedBandIndex: Int = 5 // 1 kHz reference anchor
    @Published var deltaBypass: Bool = false
    @Published var deltaBands: [BiquadBand] = ABMatcherModel.makeBands(for: .precise15)

    @Published var peakADB: Double = -96.0
    @Published var peakBDB: Double = -96.0
    @Published var driftAMS: Double = 0.0
    @Published var driftBMS: Double = 0.0
    @Published var liveSweepHz: Double = 31.25
    @Published var liveSweepSec: Double = 0.0
    @Published var actualSRA: Double = 48_000
    @Published var actualSRB: Double = 48_000
    @Published var statusMessage: String = "请选择设备 A（基准）与设备 B（待测）后点击启动"

    var manualSineHz: Double { pow(2.0, manualSineLog) }

    var selectedBandFreqHz: Double {
        guard deltaBands.indices.contains(selectedBandIndex) else { return 1000.0 }
        return deltaBands[selectedBandIndex].freq
    }

    var activeCursorFreqHz: Double? {
        switch signalMode {
        case .narrowband: return selectedBandFreqHz
        case .manualSine: return manualSineHz
        case .autoSweep: return isRunning ? liveSweepHz : 31.25
        default: return nil
        }
    }

    private let signalBank = CorrelatedSignalBank()
    private lazy var channelA = HALOutputChannel(isChannelB: false, bank: signalBank)
    private lazy var channelB = HALOutputChannel(isChannelB: true, bank: signalBank)
    private var meterTimer: Timer?

    init() {
        refreshAll()
    }

    static func makeBands(for profile: DeltaBandProfile) -> [BiquadBand] {
        switch profile {
        case .precise15:
            // Psychoacoustic spacing: octave bass (32..500), dense ear-canal/pinna treble (1k..15k)
            let specs: [(FilterKind, Double, Double)] = [
                (.ls, 32,    0.71),
                (.pk, 63,    1.41),
                (.pk, 125,   1.41),
                (.pk, 250,   1.41),
                (.pk, 500,   1.41),
                (.pk, 1000,  2.00),
                (.pk, 1600,  2.20),
                (.pk, 2500,  2.40),
                (.pk, 3200,  2.60),
                (.pk, 4000,  2.60),
                (.pk, 5500,  2.60),
                (.pk, 7000,  2.80),
                (.pk, 8500,  2.80),
                (.pk, 11000, 2.60),
                (.hs, 15000, 0.71)
            ]
            return specs.enumerated().map { idx, s in
                BiquadBand(id: idx, enabled: true, type: s.0, freq: s.1, gain: 0.0, q: s.2)
            }
        case .quick10:
            let specs: [(FilterKind, Double, Double)] = [
                (.ls, 32,    0.71),
                (.pk, 63,    1.41),
                (.pk, 125,   1.41),
                (.pk, 250,   1.41),
                (.pk, 500,   1.41),
                (.pk, 1000,  1.41),
                (.pk, 2000,  1.41),
                (.pk, 4000,  1.41),
                (.pk, 8000,  1.41),
                (.hs, 16000, 0.71)
            ]
            return specs.enumerated().map { idx, s in
                BiquadBand(id: idx, enabled: true, type: s.0, freq: s.1, gain: 0.0, q: s.2)
            }
        }
    }

    func switchBandProfile(_ profile: DeltaBandProfile) {
        bandProfile = profile
        deltaBands = Self.makeBands(for: profile)
        selectedBandIndex = min(5, deltaBands.count - 1) // 1 kHz
        pushParameters()
    }

    func selectBand(_ index: Int, activateNarrowband: Bool = false) {
        guard deltaBands.indices.contains(index) else { return }
        selectedBandIndex = index
        signalBank.ensureNarrowbandBuffer(for: deltaBands[index].freq)
        if activateNarrowband {
            signalMode = .narrowband
        }
        pushParameters()
    }

    func stepSelectedBand(by delta: Int) {
        guard !deltaBands.isEmpty else { return }
        let next = max(0, min(deltaBands.count - 1, selectedBandIndex + delta))
        selectBand(next, activateNarrowband: signalMode == .narrowband)
    }

    func refreshAll() {
        devices = CoreAudioDeviceCatalog.outputDevices()
        presets = ZLPresetLoader.discoverPresets()

        if !devices.contains(where: { $0.id == deviceA }) {
            if let apm = devices.first(where: { $0.name.localizedCaseInsensitiveContains("AirPods Max") }) {
                deviceA = apm.id
            } else if let first = devices.first {
                deviceA = first.id
            }
        }
        if !devices.contains(where: { $0.id == deviceB }) {
            if let other = devices.first(where: {
                $0.id != deviceA
                    && !$0.name.localizedCaseInsensitiveContains("AudioStage")
                    && !$0.name.localizedCaseInsensitiveContains("BlackHole")
            }) {
                deviceB = other.id
            } else if let first = devices.first {
                deviceB = first.id
            }
        }

        if presetA == .flat, let apm = presets.first(where: { $0.name.contains("5128_APM2") }) {
            presetA = apm
        }
        if presetB == .flat, let tma = presets.first(where: { $0.name.contains("TMA2_S05_E08") }) {
            presetB = tma
        }
        pushParameters()
    }

    func toggleStartStop() {
        if isRunning { stop() } else { start() }
    }

    func resyncClocks() {
        let now = HostClock.nowSec()
        channelA.resync(sharedStartHostTime: now)
        channelB.resync(sharedStartHostTime: now)
        if signalMode == .customFile && audioDurationSec > 0 {
            signalBank.seekCustomAudio(to: liveAudioSec, currentMasterTimeSec: 0.0)
        }
        if isRunning {
            statusMessage = "已重新同步双路时钟（A @ \(Int(actualSRA)) Hz | B @ \(Int(actualSRB)) Hz）"
        }
    }

    func start() {
        guard deviceA != 0, deviceB != 0 else {
            statusMessage = "请先选择两个有效的输出设备"
            return
        }
        if signalMode == .customFile && audioDurationSec > 0 {
            signalBank.seekCustomAudio(to: liveAudioSec, currentMasterTimeSec: 0.0)
        }
        let sharedStart = HostClock.nowSec()
        do {
            try channelA.start(deviceID: deviceA, sharedStartHostTime: sharedStart)
            actualSRA = channelA.actualSampleRate
            if deviceB != deviceA {
                try channelB.start(deviceID: deviceB, sharedStartHostTime: sharedStart)
                actualSRB = channelB.actualSampleRate
            } else {
                channelB.stop()
            }
            pushParameters()
            isRunning = true
            statusMessage = "运行中：A @ \(Int(actualSRA)) Hz | B @ \(Int(actualSRB)) Hz"
            meterTimer?.invalidate()
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.peakADB = self.channelA.consumePeakDB()
                    self.peakBDB = self.channelB.consumePeakDB()
                    self.driftAMS = self.channelA.currentDriftMS()
                    self.driftBMS = self.channelB.currentDriftMS()
                    if self.signalMode == .autoSweep {
                        let t = self.channelA.currentElapsedTimeSec().truncatingRemainder(dividingBy: 45.0)
                        self.liveSweepSec = max(0.0, t)
                        self.liveSweepHz = 31.25 * pow(16000.0 / 31.25, self.liveSweepSec / 45.0)
                    } else if self.signalMode == .customFile && !self.isScrubbingAudio && self.audioDurationSec > 0 {
                        let masterT = self.channelA.currentElapsedTimeSec()
                        self.liveAudioSec = self.signalBank.currentCustomFileTime(masterTimeSec: masterT)
                    }
                }
            }
        } catch {
            channelA.stop()
            channelB.stop()
            isRunning = false
            statusMessage = "启动失败：\(error.localizedDescription)"
        }
    }

    func stop() {
        meterTimer?.invalidate()
        meterTimer = nil
        channelA.stop()
        channelB.stop()
        isRunning = false
        peakADB = -96.0
        peakBDB = -96.0
        statusMessage = "已停止"
    }

    func swapEars() {
        let tmp = earRouteA
        earRouteA = earRouteB
        earRouteB = tmp
        pushParameters()
    }

    func resetDelta() {
        deltaBands = Self.makeBands(for: bandProfile)
        pushParameters()
    }

    func openAudioFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let meta = try signalBank.loadCustomAudioFile(url: url)
                loadedFileName = meta.fileName
                audioDurationSec = meta.durationSec
                loopStartSec = 0.0
                loopEndSec = meta.durationSec
                liveAudioSec = 0.0
                waveformPeaks = meta.waveformPeaks
                signalMode = .customFile
                resyncClocks()
                pushParameters()
                statusMessage = "已加载本地音频：\(meta.fileName)（\(Self.formatTime(meta.durationSec))）"
            } catch {
                statusMessage = "音频加载失败：\(error.localizedDescription)"
            }
        }
    }

    func seekAudio(to sec: Double, shiftLoopIfOutside: Bool = false) {
        guard audioDurationSec > 0 else { return }
        let clampedFull = max(0.0, min(audioDurationSec - 0.001, sec))
        let masterT = isRunning ? channelA.currentElapsedTimeSec() : 0.0
        if shiftLoopIfOutside && (clampedFull < loopStartSec || clampedFull > loopEndSec) {
            let span = max(min(1.0, audioDurationSec), loopEndSec - loopStartSec)
            let newStart = max(0.0, min(clampedFull, audioDurationSec - span))
            let newEnd = min(audioDurationSec, newStart + span)
            loopStartSec = newStart
            loopEndSec = newEnd
            signalBank.setCustomLoopRange(startSec: newStart, endSec: newEnd, currentMasterTimeSec: masterT)
        }
        let clampedInLoop = max(loopStartSec, min(loopEndSec - 0.001, clampedFull))
        liveAudioSec = clampedInLoop
        signalBank.seekCustomAudio(to: clampedInLoop, currentMasterTimeSec: masterT)
    }

    func updateLoopRange(start: Double, end: Double) {
        guard audioDurationSec > 0 else { return }
        let minGap = min(1.0, audioDurationSec)
        let s = max(0.0, min(start, audioDurationSec - minGap))
        let e = max(s + minGap, min(end, audioDurationSec))
        loopStartSec = s
        loopEndSec = e
        let masterT = isRunning ? channelA.currentElapsedTimeSec() : 0.0
        signalBank.setCustomLoopRange(startSec: s, endSec: e, currentMasterTimeSec: masterT)
        liveAudioSec = signalBank.currentCustomFileTime(masterTimeSec: masterT)
    }

    func setLoopStartToPlayhead() {
        guard signalMode == .customFile, audioDurationSec > 0 else { return }
        let minGap = min(1.0, audioDurationSec)
        let newStart = min(liveAudioSec, audioDurationSec - minGap)
        let newEnd = max(loopEndSec, newStart + minGap)
        updateLoopRange(start: newStart, end: newEnd)
    }

    func setLoopEndToPlayhead() {
        guard signalMode == .customFile, audioDurationSec > 0 else { return }
        let minGap = min(1.0, audioDurationSec)
        let newEnd = max(liveAudioSec, minGap)
        let newStart = min(loopStartSec, newEnd - minGap)
        updateLoopRange(start: newStart, end: newEnd)
    }

    func resetLoopRange() {
        guard audioDurationSec > 0 else { return }
        updateLoopRange(start: 0.0, end: audioDurationSec)
    }

    static func formatTime(_ sec: Double) -> String {
        let s = max(0.0, sec)
        let m = Int(s) / 60
        let r = s - Double(m * 60)
        return String(format: "%02d:%04.1f", m, r)
    }

    func exportDeltaJSON() {
        let devAName = devices.first(where: { $0.id == deviceA })?.name ?? "Unknown"
        let devBName = devices.first(where: { $0.id == deviceB })?.name ?? "Unknown"
        let iso = ISO8601DateFormatter().string(from: Date())
        let payload = DeltaExportPayload(
            timestamp: iso,
            referenceDevice: devAName,
            referencePreset: presetA.name,
            targetDevice: devBName,
            targetBasePreset: presetB.name,
            levelTrimA_dB: (levelTrimA * 10).rounded() / 10,
            levelTrimB_dB: (levelTrimB * 10).rounded() / 10,
            delayA_ms: (delayA * 10).rounded() / 10,
            delayB_ms: (delayB * 10).rounded() / 10,
            deltaBands: deltaBands
        )
        do {
            let url = try ZLPresetLoader.exportDelta(payload)
            statusMessage = "已导出 Delta 校准数据：\(url.lastPathComponent)"
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func exportMergedZLPreset() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let defaultDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/ZL Audio/ZL Equalizer 2/Presets", isDirectory: true)
        if FileManager.default.fileExists(atPath: defaultDir.path) {
            panel.directoryURL = defaultDir
        }
        let baseStem = presetB.name.replacingOccurrences(of: "_EQMachine_Raw", with: "")
        panel.nameFieldStringValue = "5128_\(baseStem)_QuickMerged.json"

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let preamp = try ZLPresetLoader.exportMergedZLPreset(
                    basePreset: presetB,
                    deltaBands: deltaBands,
                    to: url
                )
                refreshAll()
                statusMessage = String(format: "已快捷合并 ZL 预设：%@（Preamp %.2f dB）", url.lastPathComponent, preamp)
            } catch {
                statusMessage = "保存 ZL 预设失败：\(error.localizedDescription)"
            }
        }
    }

    func pushParameters() {
        let nbFreq = selectedBandFreqHz
        signalBank.ensureNarrowbandBuffer(for: nbFreq)
        channelA.updateParameters(
            preset: presetA,
            deltaBands: [],
            deltaBypass: true,
            levelTrimDB: levelTrimA,
            delayMS: delayA,
            earRoute: earRouteA,
            signalMode: signalMode,
            manualSineHz: manualSineHz,
            narrowbandFreqHz: nbFreq,
            playbackMode: playbackMode,
            masterVolumeDB: masterVolumeDB
        )
        channelB.updateParameters(
            preset: presetB,
            deltaBands: deltaBands,
            deltaBypass: deltaBypass,
            levelTrimDB: levelTrimB,
            delayMS: delayB,
            earRoute: earRouteB,
            signalMode: signalMode,
            manualSineHz: manualSineHz,
            narrowbandFreqHz: nbFreq,
            playbackMode: playbackMode,
            masterVolumeDB: masterVolumeDB
        )
    }

    static func shortFreqLabel(_ hz: Double) -> String {
        if hz >= 1000 {
            let k = hz / 1000.0
            return abs(k.rounded() - k) < 0.05 ? "\(Int(k.rounded()))k" : String(format: "%.1fk", k)
        }
        return "\(Int(hz.rounded()))"
    }
}

// MARK: - Live Frequency Response Canvas

struct FrequencyResponseCanvas: View {
    let presetABands: [BiquadBand]
    let presetBBands: [BiquadBand]
    let deltaBands: [BiquadBand]
    let deltaBypass: Bool
    let cursorFreqHz: Double?

    private let fMin = 20.0
    private let fMax = 20_000.0
    private let dbMin = -15.0
    private let dbMax = 15.0

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let leftPad: CGFloat = 34
            let rightPad: CGFloat = 10
            let topPad: CGFloat = 8
            let bottomPad: CGFloat = 18
            let plotW = max(1, w - leftPad - rightPad)
            let plotH = max(1, h - topPad - bottomPad)

            func xForFreq(_ f: Double) -> CGFloat {
                let norm = log(max(fMin, min(fMax, f)) / fMin) / log(fMax / fMin)
                return leftPad + CGFloat(norm) * plotW
            }
            func yForDB(_ db: Double) -> CGFloat {
                let norm = (max(dbMin, min(dbMax, db)) - dbMin) / (dbMax - dbMin)
                return topPad + CGFloat(1.0 - norm) * plotH
            }

            ctx.fill(
                Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6),
                with: .color(Color.black.opacity(0.32))
            )

            for db in [-12.0, -6.0, 0.0, 6.0, 12.0] {
                let y = yForDB(db)
                var p = Path()
                p.move(to: CGPoint(x: leftPad, y: y))
                p.addLine(to: CGPoint(x: leftPad + plotW, y: y))
                ctx.stroke(p, with: .color(.white.opacity(db == 0 ? 0.25 : 0.08)), lineWidth: db == 0 ? 1.0 : 0.7)
                ctx.draw(
                    Text(String(format: "%+.0f", db)).font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary),
                    at: CGPoint(x: leftPad - 16, y: y)
                )
            }

            let gridFreqs: [(Double, String)] = [
                (30, "30"), (60, "60"), (125, "125"), (250, "250"), (500, "500"),
                (1000, "1k"), (2000, "2k"), (4000, "4k"), (8000, "8k"), (16000, "16k")
            ]
            for (f, label) in gridFreqs {
                let x = xForFreq(f)
                var p = Path()
                p.move(to: CGPoint(x: x, y: topPad))
                p.addLine(to: CGPoint(x: x, y: topPad + plotH))
                ctx.stroke(p, with: .color(.white.opacity(0.08)), lineWidth: 0.7)
                ctx.draw(
                    Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary),
                    at: CGPoint(x: x, y: topPad + plotH + 9)
                )
            }

            if let cf = cursorFreqHz {
                let cx = xForFreq(cf)
                var p = Path()
                p.move(to: CGPoint(x: cx, y: topPad))
                p.addLine(to: CGPoint(x: cx, y: topPad + plotH))
                ctx.stroke(p, with: .color(.yellow.opacity(0.60)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
            }

            let samples = 200
            func curvePath(bands: [BiquadBand]) -> Path {
                var path = Path()
                for i in 0..<samples {
                    let f = fMin * pow(fMax / fMin, Double(i) / Double(samples - 1))
                    let db = BiquadMath.magnitudeDB(bands: bands, freq: f)
                    let pt = CGPoint(x: xForFreq(f), y: yForDB(db))
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                return path
            }

            if !presetABands.isEmpty {
                ctx.stroke(
                    curvePath(bands: presetABands),
                    with: .color(.white.opacity(0.30)),
                    style: StrokeStyle(lineWidth: 1.1, dash: [4, 4])
                )
            }
            if !presetBBands.isEmpty {
                ctx.stroke(
                    curvePath(bands: presetBBands),
                    with: .color(.cyan.opacity(0.55)),
                    lineWidth: 1.3
                )
            }
            let activeDelta = deltaBypass ? [] : deltaBands.filter { $0.enabled && abs($0.gain) >= 0.05 }
            if !activeDelta.isEmpty {
                ctx.stroke(
                    curvePath(bands: activeDelta),
                    with: .color(brandCoral),
                    lineWidth: 1.8
                )
            }
            let combined = presetBBands + activeDelta
            if !combined.isEmpty {
                ctx.stroke(
                    curvePath(bands: combined),
                    with: .color(.white.opacity(0.92)),
                    lineWidth: 1.8
                )
            }
        }
        .frame(height: 122)
    }
}

// MARK: - Vertical Band Fader Column

private struct BandFaderColumn: View {
    @Binding var band: BiquadBand
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Button(action: onSelect) {
                Text(ABMatcherModel.shortFreqLabel(band.freq))
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isSelected ? brandCoral : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("点击选中 \(Int(band.freq)) Hz 并试听对应窄带粉噪")

            Text(String(format: "%+.1f", band.gain))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(abs(band.gain) >= 0.05 ? brandCoral : .secondary)

            // Vertical slider implemented via rotated Slider in fixed frame
            ZStack {
                Slider(value: $band.gain, in: -12...12, step: 0.1)
                    .controlSize(.small)
                    .frame(width: 112)
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 26, height: 116)
            .onTapGesture(count: 2) {
                band.gain = 0.0
            }

            Button {
                band.enabled.toggle()
            } label: {
                Circle()
                    .fill(band.enabled ? (abs(band.gain) >= 0.05 ? brandCoral : .green.opacity(0.75)) : .gray.opacity(0.35))
                    .frame(width: 8, height: 8)
            }
            .buttonStyle(.plain)
            .help(band.enabled ? "已启用（点击旁通此频段）" : "已旁通（点击启用此频段）")
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 2)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? brandCoral.opacity(0.10) : Color.clear)
        )
    }
}

// MARK: - Main Content View

struct ContentView: View {
    @StateObject private var model = ABMatcherModel()

    var body: some View {
        VStack(spacing: 10) {
            topControlBar
            signalPanel
            HStack(spacing: 12) {
                channelCard(isB: false)
                channelCard(isB: true)
            }
            deltaEQPanel
            statusFooter
        }
        .padding(14)
        .frame(minWidth: 1060, minHeight: 860)
        .onChange(of: model.presetA) { _, _ in model.pushParameters() }
        .onChange(of: model.presetB) { _, _ in model.pushParameters() }
        .onChange(of: model.earRouteA) { _, _ in model.pushParameters() }
        .onChange(of: model.earRouteB) { _, _ in model.pushParameters() }
        .onChange(of: model.levelTrimA) { _, _ in model.pushParameters() }
        .onChange(of: model.levelTrimB) { _, _ in model.pushParameters() }
        .onChange(of: model.delayA) { _, _ in model.pushParameters() }
        .onChange(of: model.delayB) { _, _ in model.pushParameters() }
        .onChange(of: model.masterVolumeDB) { _, _ in model.pushParameters() }
        .onChange(of: model.playbackMode) { _, _ in model.pushParameters() }
        .onChange(of: model.signalMode) { _, _ in
            model.resyncClocks()
            model.pushParameters()
        }
        .onChange(of: model.manualSineLog) { _, _ in model.pushParameters() }
        .onChange(of: model.deltaBypass) { _, _ in model.pushParameters() }
        .onChange(of: model.deltaBands) { _, _ in model.pushParameters() }
        .background {
            Group {
                Button("") { model.toggleStartStop() }.keyboardShortcut(.space, modifiers: [])
                Button("") { model.playbackMode = .simultaneous }.keyboardShortcut("1", modifiers: [])
                Button("") { model.playbackMode = .soloA }.keyboardShortcut("2", modifiers: [])
                Button("") { model.playbackMode = .soloB }.keyboardShortcut("3", modifiers: [])
                Button("") { model.playbackMode = .autoAlternate }.keyboardShortcut("4", modifiers: [])
                Button("") { model.swapEars() }.keyboardShortcut("s", modifiers: [])
                Button("") { model.deltaBypass.toggle() }.keyboardShortcut("b", modifiers: [])
                Button("") { model.stepSelectedBand(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { model.stepSelectedBand(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { model.setLoopStartToPlayhead() }.keyboardShortcut("[", modifiers: [])
                Button("") { model.setLoopEndToPlayhead() }.keyboardShortcut("]", modifiers: [])
            }
            .opacity(0)
            .allowsHitTesting(false)
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 10) {
            Button(action: model.toggleStartStop) {
                Label(model.isRunning ? "停止播放" : "启动双路输出", systemImage: model.isRunning ? "stop.fill" : "play.fill")
                    .frame(minWidth: 112)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isRunning ? brandCoral : .accentColor)
            .fixedSize()

            Picker("模式", selection: $model.playbackMode) {
                ForEach(PlaybackMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Button(action: model.swapEars) {
                Label("左右互换", systemImage: "arrow.left.arrow.right")
            }
            .fixedSize()
            .help("快捷键 S：左右耳声道互换")

            Button(action: model.resyncClocks) {
                Label("对齐时钟", systemImage: "clock.arrow.2.circlepath")
            }
            .fixedSize()
            .help("重新同步双路硬件采样时钟")

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Text("总音量")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $model.masterVolumeDB, in: -30...0, step: 0.5)
                    .frame(width: 96)
                Text(String(format: "%+.1f dB", model.masterVolumeDB))
                    .font(.caption.monospacedDigit())
                    .frame(width: 54, alignment: .trailing)
            }
            .fixedSize()

            Button(action: model.refreshAll) {
                Image(systemName: "arrow.clockwise")
            }
            .fixedSize()
            .help("刷新设备与 ZL 预设列表")
        }
    }

    private var signalPanel: some View {
        GroupBox("测试信号源（双耳同步相干）") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(SignalMode.allCases) { mode in
                        Button(mode.rawValue) {
                            if mode == .customFile && model.loadedFileName == "未加载音频" {
                                model.openAudioFile()
                            } else {
                                model.signalMode = mode
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(model.signalMode == mode ? brandCoral : .secondary)
                        .controlSize(.small)
                    }
                    Spacer()
                    if model.signalMode == .narrowband {
                        Text(String(format: "当前窄带中心：%.0f Hz（←/→ 键切换频点）", model.selectedBandFreqHz))
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(brandCoral)
                    }
                }

                if model.signalMode == .manualSine {
                    HStack(spacing: 10) {
                        Text("纯音频率")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $model.manualSineLog, in: log2(20.0)...log2(16000.0))
                        Text(String(format: "%.0f Hz", model.manualSineHz))
                            .font(.body.monospacedDigit().bold())
                            .foregroundStyle(brandCoral)
                            .frame(width: 78, alignment: .trailing)
                    }
                } else if model.signalMode == .autoSweep {
                    HStack(spacing: 12) {
                        Text("45s 倍频程扫频（每 5 秒整 1 个倍频程）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "实时频率：%.0f Hz  (%.1fs / 45s)", model.liveSweepHz, model.liveSweepSec))
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(brandCoral)
                    }
                } else if model.signalMode == .customFile {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("当前文件：\(model.loadedFileName)")
                                .font(.caption.bold())
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if model.audioDurationSec > 0 {
                                Text("\(ABMatcherModel.formatTime(model.liveAudioSec)) / \(ABMatcherModel.formatTime(model.audioDurationSec))")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundStyle(brandCoral)

                                Text(String(
                                    format: "循环 %@ – %@ (%.1fs)",
                                    ABMatcherModel.formatTime(model.loopStartSec),
                                    ABMatcherModel.formatTime(model.loopEndSec),
                                    max(0.0, model.loopEndSec - model.loopStartSec)
                                ))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if model.audioDurationSec > 0 {
                                Button("设 A") { model.setLoopStartToPlayhead() }
                                    .controlSize(.mini)
                                    .help("快捷键 [ ：将当前播放位置设为循环起点 A")
                                Button("设 B") { model.setLoopEndToPlayhead() }
                                    .controlSize(.mini)
                                    .help("快捷键 ] ：将当前播放位置设为循环终点 B")
                                Button("全曲") { model.resetLoopRange() }
                                    .controlSize(.mini)
                                    .help("重置循环区间为整首音频（或双击波形条）")
                            }

                            Button("选择音频文件...") { model.openAudioFile() }
                                .controlSize(.small)
                        }

                        if model.audioDurationSec > 0 {
                            AudioLoopRangeBar(
                                duration: model.audioDurationSec,
                                loopStart: model.loopStartSec,
                                loopEnd: model.loopEndSec,
                                playhead: model.liveAudioSec,
                                waveformPeaks: model.waveformPeaks,
                                onScrubStart: { model.isScrubbingAudio = true },
                                onScrubEnd: { model.isScrubbingAudio = false },
                                onSeek: { sec, shift in model.seekAudio(to: sec, shiftLoopIfOutside: shift) },
                                onLoopChange: { s, e in model.updateLoopRange(start: s, end: e) },
                                onResetLoop: { model.resetLoopRange() }
                            )
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    private func channelCard(isB: Bool) -> some View {
        let title = isB ? "通道 B — 待测耳机（如 TMA-2）" : "通道 A — 基准耳机（如 AirPods Max 2）"
        let devBinding = isB ? $model.deviceB : $model.deviceA
        let presetBinding = isB ? $model.presetB : $model.presetA
        let earBinding = isB ? $model.earRouteB : $model.earRouteA
        let trimBinding = isB ? $model.levelTrimB : $model.levelTrimA
        let delayBinding = isB ? $model.delayB : $model.delayA
        let peak = isB ? model.peakBDB : model.peakADB

        return GroupBox(title) {
            VStack(alignment: .leading, spacing: 7) {
                Picker("输出设备", selection: devBinding) {
                    ForEach(model.devices) { d in
                        Text("\(d.name) (\(Int(d.nominalSampleRate / 1000))k)").tag(d.id)
                    }
                }
                .disabled(model.isRunning)

                Picker("ZL 预设", selection: presetBinding) {
                    ForEach(model.presets) { p in
                        Text("\(p.name) (\(p.bands.count)段)").tag(p)
                    }
                }

                HStack {
                    Text("声道")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: earBinding) {
                        ForEach(EarRoute.allCases) { r in
                            Text(r.rawValue).tag(r)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack {
                    Text("响度微调")
                        .font(.caption)
                        .frame(width: 54, alignment: .leading)
                    Slider(value: trimBinding, in: -24...12, step: 0.1)
                    Text(String(format: "%+.1f dB", trimBinding.wrappedValue))
                        .font(.caption.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }

                HStack {
                    Text("延时对齐")
                        .font(.caption)
                        .frame(width: 54, alignment: .leading)
                    Slider(value: delayBinding, in: 0...300, step: 0.5)
                    Text(String(format: "%.1f ms", delayBinding.wrappedValue))
                        .font(.caption.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }

                HStack {
                    Text("输出峰值")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView(value: max(0.0, min(1.0, (peak + 60.0) / 60.0)))
                        .tint(peak > -1.0 ? brandCoral : .green)
                    Text(peak <= -90 ? "-∞" : String(format: "%.1f dB", peak))
                        .font(.caption.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .padding(6)
        }
    }

    private var deltaEQPanel: some View {
        GroupBox {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("通道 B 定量微调（Delta EQ）")
                        .font(.headline)

                    Picker("", selection: Binding(
                        get: { model.bandProfile },
                        set: { model.switchBandProfile($0) }
                    )) {
                        ForEach(DeltaBandProfile.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)

                    HStack(spacing: 6) {
                        legendDot(.white.opacity(0.35), "A 基准")
                        legendDot(.cyan.opacity(0.7), "B 原始")
                        legendDot(brandCoral, "Delta")
                        legendDot(.white, "B 合成")
                    }
                    .font(.caption2)

                    Spacer()

                    Toggle("旁通 (B)", isOn: $model.deltaBypass)
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    Button("归零") { model.resetDelta() }
                        .controlSize(.small)

                    Button("快捷合并 ZL") { model.exportMergedZLPreset() }
                        .controlSize(.small)
                        .help("直接叠加原始预设与 Delta 频段，适合无拟合环境时临时独立使用")

                    Button(action: model.exportDeltaJSON) {
                        Label("导出 Delta 数据", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(brandCoral)
                    .controlSize(.small)
                    .help("导出精确 Delta 偏移表，用于连续曲线合成与最优最小相位重拟合")
                }

                FrequencyResponseCanvas(
                    presetABands: model.presetA.bands,
                    presetBBands: model.presetB.bands,
                    deltaBands: model.deltaBands,
                    deltaBypass: model.deltaBypass,
                    cursorFreqHz: model.activeCursorFreqHz
                )

                // Compact side-by-side vertical fader bank (all 15 or 10 bands visible at once)
                HStack(spacing: 4) {
                    ForEach(model.deltaBands.indices, id: \.self) { idx in
                        BandFaderColumn(
                            band: $model.deltaBands[idx],
                            isSelected: model.selectedBandIndex == idx,
                            onSelect: { model.selectBand(idx, activateNarrowband: true) }
                        )
                    }
                }

                // Selected band precision parameter inspector (Type / Freq / Q / Gain)
                if model.deltaBands.indices.contains(model.selectedBandIndex) {
                    selectedBandInspector(band: $model.deltaBands[model.selectedBandIndex])
                }
            }
            .padding(6)
        }
    }

    private func selectedBandInspector(band: Binding<BiquadBand>) -> some View {
        HStack(spacing: 10) {
            Text("当前选中频段精调")
                .font(.caption.bold())
                .foregroundStyle(brandCoral)

            Picker("", selection: band.type) {
                ForEach(FilterKind.allCases) { k in
                    Text(k.rawValue).tag(k)
                }
            }
            .labelsHidden()
            .frame(width: 62)

            Text("Freq")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { log2(band.wrappedValue.freq) },
                    set: { band.wrappedValue.freq = (pow(2.0, $0)).rounded() }
                ),
                in: log2(25.0)...log2(16000.0)
            )
            .frame(maxWidth: 160)
            Text(String(format: "%5.0f Hz", band.wrappedValue.freq))
                .font(.caption.monospacedDigit())
                .frame(width: 58, alignment: .trailing)

            Text("Gain")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: band.gain, in: -12...12, step: 0.1)
                .frame(maxWidth: 150)
            Text(String(format: "%+5.1f dB", band.wrappedValue.gain))
                .font(.caption.monospacedDigit())
                .foregroundStyle(abs(band.wrappedValue.gain) >= 0.05 ? brandCoral : .secondary)
                .frame(width: 58, alignment: .trailing)

            Text("Q")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: band.q, in: 0.4...8.0, step: 0.05)
                .frame(width: 100)
            Text(String(format: "%.2f", band.wrappedValue.q))
                .font(.caption.monospacedDigit())
                .frame(width: 38, alignment: .trailing)

            Spacer()

            Button("本段归零") { band.wrappedValue.gain = 0.0 }
                .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.white.opacity(0.05))
        )
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private var statusFooter: some View {
        HStack(spacing: 10) {
            Text(model.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.isRunning {
                Text(String(format: "PLL 锁相：A %+.2fms · B %+.2fms", model.driftAMS, model.driftBMS))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.green.opacity(0.85))
            }
            Spacer()
            Text("快捷键：Space 启停 · 1/2/3/4 切模式 · ←/→ 切频点 · [ / ] 设 A/B 循环 · S 左右互换 · B 旁通")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Local Audio Waveform Scrubber & A-B Loop Range Bar

private struct AudioLoopRangeBar: View {
    let duration: Double
    let loopStart: Double
    let loopEnd: Double
    let playhead: Double
    let waveformPeaks: [Float]
    let onScrubStart: () -> Void
    let onScrubEnd: () -> Void
    let onSeek: (Double, Bool) -> Void
    let onLoopChange: (Double, Double) -> Void
    let onResetLoop: () -> Void

    private enum DragTarget {
        case none, startHandle, endHandle, playhead
    }

    private final class DragStateBox: ObservableObject {
        var target: DragTarget = .none
    }

    @StateObject private var dragBox = DragStateBox()

    var body: some View {
        GeometryReader { geo in
            let w = max(1.0, Double(geo.size.width))
            let h = Double(geo.size.height)
            let padX = 8.0
            let trackW = max(1.0, w - padX * 2.0)
            let xForSec: (Double) -> Double = { sec in
                padX + max(0.0, min(1.0, sec / max(0.001, duration))) * trackW
            }
            let secForX: (Double) -> Double = { x in
                max(0.0, min(1.0, (x - padX) / trackW)) * duration
            }

            let xStart = xForSec(loopStart)
            let xEnd = xForSec(loopEnd)
            let xPlay = xForSec(playhead)

            Canvas { ctx, size in
                let bgRect = CGRect(origin: .zero, size: size)
                ctx.fill(Path(roundedRect: bgRect, cornerRadius: 6), with: .color(Color.black.opacity(0.32)))

                if !waveformPeaks.isEmpty {
                    let count = waveformPeaks.count
                    let barStep = trackW / Double(count)
                    let barW = max(1.2, barStep * 0.65)
                    let midY = h * 0.5
                    let maxHalfH = h * 0.38
                    for i in 0..<count {
                        let bx = padX + (Double(i) + 0.5) * barStep
                        let amp = max(0.06, Double(waveformPeaks[i]))
                        let bh = amp * maxHalfH * 2.0
                        let rect = CGRect(x: bx - barW * 0.5, y: midY - bh * 0.5, width: barW, height: bh)
                        let inLoop = bx >= xStart && bx <= xEnd
                        ctx.fill(
                            Path(roundedRect: rect, cornerRadius: 0.7),
                            with: .color(inLoop ? Color.white.opacity(0.45) : Color.white.opacity(0.14))
                        )
                    }
                }

                let loopRect = CGRect(x: xStart, y: 1.5, width: max(2.0, xEnd - xStart), height: h - 3.0)
                ctx.fill(Path(roundedRect: loopRect, cornerRadius: 4), with: .color(brandCoral.opacity(0.18)))
                ctx.stroke(Path(roundedRect: loopRect, cornerRadius: 4), with: .color(brandCoral.opacity(0.55)), lineWidth: 1.0)

                let handleW = 7.0
                let leftHandle = CGRect(x: xStart - handleW * 0.5, y: 1.0, width: handleW, height: h - 2.0)
                let rightHandle = CGRect(x: xEnd - handleW * 0.5, y: 1.0, width: handleW, height: h - 2.0)
                ctx.fill(Path(roundedRect: leftHandle, cornerRadius: 3), with: .color(brandCoral))
                ctx.fill(Path(roundedRect: rightHandle, cornerRadius: 3), with: .color(brandCoral))

                for hx in [xStart, xEnd] {
                    var grip = Path()
                    grip.move(to: CGPoint(x: hx, y: h * 0.30))
                    grip.addLine(to: CGPoint(x: hx, y: h * 0.70))
                    ctx.stroke(grip, with: .color(.white.opacity(0.85)), lineWidth: 1.2)
                }

                var pLine = Path()
                pLine.move(to: CGPoint(x: xPlay, y: 2.0))
                pLine.addLine(to: CGPoint(x: xPlay, y: h - 2.0))
                ctx.stroke(pLine, with: .color(.white), lineWidth: 1.8)

                let capRect = CGRect(x: xPlay - 4.0, y: 1.0, width: 8.0, height: 5.0)
                ctx.fill(Path(roundedRect: capRect, cornerRadius: 2), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = Double(value.location.x)
                        if dragBox.target == .none {
                            onScrubStart()
                            let distStart = abs(Double(value.startLocation.x) - xStart)
                            let distEnd = abs(Double(value.startLocation.x) - xEnd)
                            let hitRadius = 12.0
                            if distStart <= hitRadius && distStart <= distEnd {
                                dragBox.target = .startHandle
                            } else if distEnd <= hitRadius {
                                dragBox.target = .endHandle
                            } else {
                                dragBox.target = .playhead
                                onSeek(secForX(x), true)
                                return
                            }
                        }
                        let t = secForX(x)
                        let minGap = min(1.0, duration)
                        switch dragBox.target {
                        case .startHandle:
                            onLoopChange(min(t, loopEnd - minGap), loopEnd)
                        case .endHandle:
                            onLoopChange(loopStart, max(t, loopStart + minGap))
                        case .playhead:
                            onSeek(t, false)
                        case .none:
                            break
                        }
                    }
                    .onEnded { _ in
                        dragBox.target = .none
                        onScrubEnd()
                    }
            )
            .onTapGesture(count: 2) {
                onResetLoop()
            }
        }
        .frame(height: 36)
        .help("拖动两侧红色手柄设定 A-B 循环区间；点击或拖动轨道跳转播放位置；双击重置全曲")
    }
}

@main
struct HeadphoneABMatcherApp: App {
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("AudioStage — Headphone A/B Matcher") {
            ContentView()
        }
        .windowResizability(.contentMinSize)
    }
}
