// Checks whether Apple Music decodes Dolby Atmos to discrete 9.1.6 on BlackHole 16ch.
// Build: swiftc -O -swift-version 6 Scripts/atmos-layout-check.swift -o build/tools/atmos-layout-check
// It only ever writes the preferred channel layout of BlackHole 16ch, and puts it back.
// Before measuring: quit AudioStage, make BlackHole 16ch the default output by hand, and set Dolby Atmos to
// Automatic in Music. Always On can mix down to two channels first, which would make the result worthless.
// With --tag, Music drops channels and fills Lw and Ltm on one side only (2026-12-29). Do not read that as 9.1.6.

import AVFoundation
import AppKit
import AudioToolbox
import CoreAudio
import Foundation

enum Config {
    static let blackHoleUID = "BlackHole16ch_UID"
    static let appBundleID = "io.github.formlesselephant.AudioStage"
    static let channels = 16
    static let blocksPerSecond = 10

    /// A channel whose 100 ms blocks never exceed this RMS carries no signal.
    static let activeBlockDB = -80.0
    /// Energy left after the best fixed mix of the other channels, relative to the channel itself.
    /// A true Float32 copy or fixed mix leaves less than -90 dB, and an object panned between speakers
    /// over time leaves far more than -30 dB. -30 dB (0.1 % of the energy) allows for dither or slight
    /// processing on a copy. A decorrelated (filtered or delayed) upmix would still count as independent.
    static let independentResidualDB = -30.0
    static let floorDB = -120.0
    static let ridge = 1e-9
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Channel layouts

let layoutHeaderSize = 12  // tag, bitmap, description count
let layoutDescriptionSize = MemoryLayout<AudioChannelDescription>.stride

func layoutName(_ label: AudioChannelLabel) -> String {
    let names: [AudioChannelLabel: String] = [
        0: "Unused", 1: "L", 2: "R", 3: "C", 4: "LFE", 5: "Ls", 6: "Rs", 10: "Lsd", 11: "Rsd",
        13: "Vhl", 15: "Vhr", 16: "TBL", 18: "TBR", 33: "Rls", 34: "Rrs", 35: "Lw", 36: "Rw",
        49: "Ltm", 51: "Rtm", 52: "Ltr", 54: "Rtr",
    ]
    return names[label] ?? "?"
}

func tagLabels(_ tag: AudioChannelLayoutTag) throws -> [AudioChannelLabel] {
    var tag = tag
    var size: UInt32 = 0
    let qualifier = UInt32(MemoryLayout<AudioChannelLayoutTag>.size)
    var status = AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForTag, qualifier, &tag, &size)
    guard status == noErr, size >= layoutHeaderSize else { throw Failure("System does not know layout tag \(tag) (\(status))") }
    var data = Data(count: Int(size))
    status = data.withUnsafeMutableBytes {
        AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForTag, qualifier, &tag, &size, $0.baseAddress!)
    }
    guard status == noErr else { throw Failure("Cannot expand layout tag \(tag) (\(status))") }
    return descriptionLabels(data)
}

func word(_ data: Data, _ offset: Int) -> UInt32 {
    data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
}

func descriptionLabels(_ data: Data) -> [AudioChannelLabel] {
    guard data.count >= layoutHeaderSize else { return [] }
    let count = min(Int(word(data, 8)), (data.count - layoutHeaderSize) / layoutDescriptionSize)
    return (0..<count).map { word(data, layoutHeaderSize + $0 * layoutDescriptionSize) }
}

/// Labels of a stored layout, expanding a tag-only layout. Empty for bitmap layouts.
func resolvedLabels(_ data: Data) -> [AudioChannelLabel] {
    guard data.count >= layoutHeaderSize else { return [] }
    let tag = word(data, 0)
    if tag == kAudioChannelLayoutTag_UseChannelDescriptions { return descriptionLabels(data) }
    if tag == kAudioChannelLayoutTag_UseChannelBitmap { return [] }
    return (try? tagLabels(tag)) ?? []
}

func explicitLayout(_ labels: [AudioChannelLabel]) -> Data {
    var data = Data(count: layoutHeaderSize + labels.count * layoutDescriptionSize)
    data.withUnsafeMutableBytes { raw in
        raw.storeBytes(of: kAudioChannelLayoutTag_UseChannelDescriptions, toByteOffset: 0, as: UInt32.self)
        raw.storeBytes(of: UInt32(labels.count), toByteOffset: 8, as: UInt32.self)
        for (i, label) in labels.enumerated() {
            raw.storeBytes(of: label, toByteOffset: layoutHeaderSize + i * layoutDescriptionSize, as: UInt32.self)
        }
    }
    return data
}

func padded(_ labels: [AudioChannelLabel]) -> [AudioChannelLabel] {
    labels + Array(repeating: kAudioChannelLabel_Unused, count: max(0, Config.channels - labels.count))
}

func describe(_ labels: [AudioChannelLabel]) -> String {
    labels.enumerated().map { "  ch\($0.offset + 1) \(layoutName($0.element)) (\($0.element))" }.joined(separator: "\n")
}

/// Labels present in 9.1.6 but not in 7.1.4, as the system defines the two tags.
func extraLabels() throws -> Set<AudioChannelLabel> {
    Set(try tagLabels(kAudioChannelLayoutTag_Atmos_9_1_6))
        .subtracting(try tagLabels(kAudioChannelLayoutTag_Atmos_7_1_4))
}

// MARK: - Device access

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func readValue<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                   _ scope: AudioObjectPropertyScope, _ initial: T) throws -> T {
    var property = address(selector, scope)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0)
    }
    guard status == noErr else { throw Failure("Reading property \(selector) failed (\(status))") }
    return value
}

func deviceUID(_ id: AudioDeviceID) throws -> String {
    var property = address(kAudioDevicePropertyDeviceUID)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0)
    }
    guard status == noErr, let value else { throw Failure("Reading device UID failed (\(status))") }
    return value.takeRetainedValue() as String
}

func findBlackHole() throws -> AudioDeviceID {
    var property = address(kAudioHardwarePropertyTranslateUIDToDevice)
    var uid = Config.blackHoleUID as CFString
    var id = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = withUnsafeMutablePointer(to: &uid) {
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property,
                                   UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
    }
    guard status == noErr, id != kAudioObjectUnknown, try deviceUID(id) == Config.blackHoleUID else {
        throw Failure("BlackHole 16ch (UID \(Config.blackHoleUID)) not found")
    }
    return id
}

func channelCount(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) throws -> Int {
    var property = address(kAudioDevicePropertyStreamConfiguration, scope)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr, size > 0 else {
        throw Failure("Cannot read the stream configuration")
    }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, raw) == noErr else {
        throw Failure("Cannot read the stream configuration")
    }
    return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        .reduce(0) { $0 + Int($1.mNumberChannels) }
}

func readLayout(_ id: AudioDeviceID) throws -> Data {
    var property = address(kAudioDevicePropertyPreferredChannelLayout, kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    var status = AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size)
    guard status == noErr, size >= layoutHeaderSize else { throw Failure("Cannot size the channel layout (\(status))") }
    var data = Data(count: Int(size))
    status = data.withUnsafeMutableBytes {
        AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0.baseAddress!)
    }
    guard status == noErr else { throw Failure("Cannot read the channel layout (\(status))") }
    return data.prefix(Int(size))
}

func writeLayout(_ id: AudioDeviceID, _ data: Data) throws {
    var property = address(kAudioDevicePropertyPreferredChannelLayout, kAudioObjectPropertyScopeOutput)
    let status = data.withUnsafeBytes {
        AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(data.count), $0.baseAddress!)
    }
    guard status == noErr else { throw Failure("Writing the channel layout failed (\(status))") }
}

/// The HAL may apply a write asynchronously, so poll for up to 2 s.
func waitForLayout(_ id: AudioDeviceID, _ matches: (Data) -> Bool) -> Bool {
    for _ in 0..<40 {
        if let now = try? readLayout(id), matches(now) { return true }
        usleep(50_000)
    }
    return false
}

func restoreLayout(_ original: Data) throws {
    var last: Error = Failure("unknown")
    for _ in 0..<3 {
        do {
            // Look the device up again: its ID changes if coreaudiod restarts.
            let id = try findBlackHole()
            try writeLayout(id, original)
            if waitForLayout(id, { $0 == original }) { return }
            last = Failure("read-back differs from the saved bytes")
        } catch { last = error }
        usleep(500_000)
    }
    throw Failure("Restore failed: \(last)")
}

// MARK: - Capture (realtime)

/// Offsets inside one block record.
enum Record {
    static let frames = 0
    static let peak = 1
    static let covariance = 1 + Config.channels  // upper triangle; the diagonal is the sum of squares
    static let size = covariance + Config.channels * Config.channels
}

/// Trivial fields only, so the IOProc never touches reference counts.
struct Capture {
    let records: UnsafeMutablePointer<Double>
    let frame: UnsafeMutablePointer<Double>
    let capacity: Int
    let blockFrames: Int
    var filled = 0
    var completed = 0
    var callbacks = 0
    var badCallbacks = 0

    static func allocate(seconds: Int, rate: Double) -> UnsafeMutablePointer<Capture> {
        let capacity = seconds * Config.blocksPerSecond + 20
        let records = UnsafeMutablePointer<Double>.allocate(capacity: capacity * Record.size)
        records.initialize(repeating: 0, count: capacity * Record.size)
        let frame = UnsafeMutablePointer<Double>.allocate(capacity: Config.channels)
        frame.initialize(repeating: 0, count: Config.channels)
        let capture = UnsafeMutablePointer<Capture>.allocate(capacity: 1)
        capture.initialize(to: Capture(records: records, frame: frame, capacity: capacity,
                                       blockFrames: max(1, Int(rate) / Config.blocksPerSecond)))
        return capture
    }

    static func free(_ capture: UnsafeMutablePointer<Capture>) {
        capture.pointee.records.deallocate()
        capture.pointee.frame.deallocate()
        capture.deallocate()
    }

    /// Completed blocks still held by the ring, plus the unfinished one.
    func blocks() -> [[Double]] {
        let total = completed + (filled > 0 ? 1 : 0)
        return (max(0, total - capacity)..<total).map {
            Array(UnsafeBufferPointer(start: records + ($0 % capacity) * Record.size, count: Record.size))
        }
    }
}

func accumulate(_ capture: UnsafeMutablePointer<Capture>, _ list: UnsafePointer<AudioBufferList>) {
    capture.pointee.callbacks &+= 1
    let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
    var frames = Int.max
    var total = 0
    var b = 0
    while b < buffers.count {
        let buffer = buffers[b]
        let width = Int(buffer.mNumberChannels)
        if width > 0, buffer.mData != nil {
            frames = min(frames, Int(buffer.mDataByteSize) / (width &* 4))
        } else {
            frames = 0
        }
        total &+= width
        b &+= 1
    }
    guard total == Config.channels, frames > 0, frames != Int.max else {
        capture.pointee.badCallbacks &+= 1
        return
    }

    let n = Config.channels
    let x = capture.pointee.frame
    var f = 0
    while f < frames {
        var channel = 0
        var index = 0
        while index < buffers.count {
            let buffer = buffers[index]
            let width = Int(buffer.mNumberChannels)
            let samples = buffer.mData!.assumingMemoryBound(to: Float32.self)
            var c = 0
            while c < width {
                let value = samples[f &* width &+ c]
                x[channel] = value.isFinite ? Double(value) : 0
                channel &+= 1
                c &+= 1
            }
            index &+= 1
        }

        let record = capture.pointee.records + (capture.pointee.completed % capture.pointee.capacity) &* Record.size
        if capture.pointee.filled == 0 { record.update(repeating: 0, count: Record.size) }
        var i = 0
        while i < n {
            let value = x[i]
            if abs(value) > record[Record.peak &+ i] { record[Record.peak &+ i] = abs(value) }
            if value != 0 {
                var j = i
                while j < n {
                    record[Record.covariance &+ i &* n &+ j] += value * x[j]
                    j &+= 1
                }
            }
            i &+= 1
        }
        record[Record.frames] += 1
        capture.pointee.filled &+= 1
        if capture.pointee.filled >= capture.pointee.blockFrames {
            capture.pointee.filled = 0
            capture.pointee.completed &+= 1
        }
        f &+= 1
    }
}

func captureProc(_: AudioObjectID, _: UnsafePointer<AudioTimeStamp>, input: UnsafePointer<AudioBufferList>,
                 _: UnsafePointer<AudioTimeStamp>, _: UnsafeMutablePointer<AudioBufferList>,
                 _: UnsafePointer<AudioTimeStamp>, client: UnsafeMutableRawPointer?) -> OSStatus {
    if let client { accumulate(client.assumingMemoryBound(to: Capture.self), input) }
    return noErr
}

// MARK: - Analysis

struct ChannelResult: Codable {
    let channel: Int
    let label: String
    let rmsDBFS: Double
    let peakDBFS: Double
    let activeBlockShare: Double
}

struct ExtraResult: Codable {
    let channel: Int
    let label: String
    let verdict: String
    let residualDB: Double?
    let largestCorrelation: Double?
    let correlatedWith: String?
}

struct Report: Codable {
    var layout = ""
    var sampleRate = 0.0
    var seconds = 0.0
    var blocks = 0
    var channels: [ChannelResult] = []
    var extra: [ExtraResult] = []
    var verdict = ""
    var allZero = false
}

func decibels(power: Double) -> Double {
    power > 0 ? max(Config.floorDB, 10 * log10(power)) : Config.floorDB
}

/// Solves a symmetric positive definite system by Cholesky decomposition.
func solve(_ a: [[Double]], _ b: [Double]) -> [Double] {
    let n = b.count
    var l = a
    for i in 0..<n {
        for j in 0...i {
            var sum = a[i][j]
            for k in 0..<j { sum -= l[i][k] * l[j][k] }
            l[i][j] = i == j ? max(sum, Config.ridge * 1e-3).squareRoot() : sum / l[j][j]
        }
    }
    var x = b
    for i in 0..<n {
        for k in 0..<i { x[i] -= l[i][k] * x[k] }
        x[i] /= l[i][i]
    }
    for i in stride(from: n - 1, through: 0, by: -1) {
        for k in (i + 1)..<max(n, i + 1) { x[i] -= l[k][i] * x[k] }
        x[i] /= l[i][i]
    }
    return x
}

func analyse(_ blocks: [[Double]], labels: [AudioChannelLabel], extras: Set<AudioChannelLabel>) -> Report {
    let n = Config.channels
    var frames = 0.0
    var c = Array(repeating: Array(repeating: 0.0, count: n), count: n)
    var peaks = Array(repeating: 0.0, count: n)
    var active = Array(repeating: 0, count: n)
    for block in blocks where block[Record.frames] > 0 {
        frames += block[Record.frames]
        for i in 0..<n {
            peaks[i] = max(peaks[i], block[Record.peak + i])
            let power = block[Record.covariance + i * n + i] / block[Record.frames]
            if decibels(power: power) > Config.activeBlockDB { active[i] += 1 }
            for j in i..<n {
                c[i][j] += block[Record.covariance + i * n + j]
                c[j][i] = c[i][j]
            }
        }
    }

    func name(_ i: Int) -> String { i < labels.count ? layoutName(labels[i]) : "?" }
    var report = Report()
    report.blocks = blocks.count
    report.allZero = peaks.allSatisfy { $0 == 0 }
    report.channels = (0..<n).map { i in
        ChannelResult(channel: i + 1, label: name(i), rmsDBFS: decibels(power: frames > 0 ? c[i][i] / frames : 0),
                      peakDBFS: decibels(power: peaks[i] * peaks[i]),
                      activeBlockShare: blocks.isEmpty ? 0 : Double(active[i]) / Double(blocks.count))
    }

    for t in 0..<min(n, labels.count) where extras.contains(labels[t]) {
        guard active[t] > 0 else {
            report.extra.append(ExtraResult(channel: t + 1, label: name(t), verdict: "no signal",
                                            residualDB: nil, largestCorrelation: nil, correlatedWith: nil))
            continue
        }
        // Solve on unit-normalised channels so the regularisation treats quiet and loud ones alike.
        let others = (0..<n).filter { $0 != t && c[$0][$0] > 0 }
        func r(_ i: Int, _ j: Int) -> Double { c[i][j] / (c[i][i] * c[j][j]).squareRoot() }
        let a = others.map { i in others.map { j in r(i, j) + (i == j ? Config.ridge : 0) } }
        let b = others.map { r($0, t) }
        let w = others.isEmpty ? [] : solve(a, b)
        var residual = 1.0
        for i in others.indices {
            residual -= 2 * w[i] * b[i]
            for j in others.indices { residual += w[i] * w[j] * r(others[i], others[j]) }
        }
        let residualDB = decibels(power: residual)
        let closest = others.max { abs(r($0, t)) < abs(r($1, t)) }
        report.extra.append(ExtraResult(
            channel: t + 1, label: name(t),
            verdict: residualDB > Config.independentResidualDB ? "independent signal" : "copy or fixed mix",
            residualDB: residualDB, largestCorrelation: closest.map { r($0, t) }, correlatedWith: closest.map(name)))
    }

    let verdicts = Set(report.extra.map(\.verdict))
    if report.extra.isEmpty {
        report.verdict = "not applicable (the layout has no channels beyond 7.1.4)"
    } else if verdicts.contains("independent signal") {
        report.verdict = "independent signal"
    } else if verdicts.contains("copy or fixed mix") {
        report.verdict = "copy or fixed mix"
    } else {
        report.verdict = "no signal"
    }
    return report
}

func show(_ report: Report) {
    print("\nch  label    RMS dBFS  peak dBFS  blocks > \(Int(Config.activeBlockDB)) dBFS")
    for r in report.channels {
        print(String(format: "%2d  %@ %9.1f  %9.1f  %6.1f %%", r.channel,
                     r.label.padding(toLength: 7, withPad: " ", startingAt: 0) as NSString,
                     r.rmsDBFS, r.peakDBFS, 100 * r.activeBlockShare))
    }
    if !report.extra.isEmpty { print("\nChannels that 7.1.4 does not have:") }
    for e in report.extra {
        var line = "  \(e.label) (ch\(e.channel)): \(e.verdict)"
        if let residual = e.residualDB { line += String(format: ", unexplained %.1f dB", residual) }
        if let corr = e.largestCorrelation, let with = e.correlatedWith {
            line += String(format: ", largest correlation %.3f with ", corr) + with
        }
        print(line)
    }
    let detail = report.extra.map { "\($0.label): \($0.verdict)" }.joined(separator: "; ")
    print("\nResult: \(report.verdict)" + (detail.isEmpty ? "" : " [\(detail)]"))
}

// MARK: - Commands

/// Turns termination signals into a flag, so the normal restore path runs.
final class Interrupt: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    private var sources: [DispatchSourceSignal] = []

    var raised: Bool { lock.withLock { flag } }

    init() {
        signal(SIGPIPE, SIG_IGN)  // a closed output pipe must not kill us before the restore
        for number in [SIGINT, SIGTERM, SIGHUP, SIGQUIT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [self] in lock.withLock { flag = true } }
            source.resume()
            sources.append(source)
        }
    }

    /// Returns false if interrupted.
    func sleep(_ seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !raised && Date() < end { usleep(50_000) }
        return !raised
    }
}

func requireMicrophone() throws {
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
        print("Requesting microphone access (needed to read BlackHole's input)...")
        let done = DispatchSemaphore(value: 0)
        AVCaptureDevice.requestAccess(for: .audio) { _ in done.signal() }
        _ = done.wait(timeout: .now() + 60)
    }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw Failure("Microphone access is not granted to the app running this tool "
            + "(System Settings > Privacy & Security > Microphone). Nothing was changed or measured.")
    }
}

struct Options {
    var layout = ""
    var seconds = 0
    var settle = 8
    var backup: String?
    var json: String?
    var allowRunning = false
    var useTag = false

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        func value(_ flag: String) throws -> String {
            guard let next = rest.popFirst() else { throw Failure("\(flag) needs a value") }
            return next
        }
        while let flag = rest.popFirst() {
            switch flag {
            case "--layout": layout = try value(flag)
            case "--seconds": seconds = Int(try value(flag)) ?? 0
            case "--settle": settle = Int(try value(flag)) ?? -1
            case "--backup": backup = try value(flag)
            case "--json": json = try value(flag)
            case "--allow-running": allowRunning = true
            case "--tag": useTag = true  // name the system layout instead of listing the speakers
            default: throw Failure("Unknown option \(flag)")
            }
        }
        guard ["9.1.6", "7.1.4", "keep"].contains(layout) else { throw Failure("--layout must be 9.1.6, 7.1.4 or keep") }
        guard (1...600).contains(seconds) else { throw Failure("--seconds must be 1 to 600") }
        guard (0...120).contains(settle) else { throw Failure("--settle must be 0 to 120") }
    }
}

func measure(_ options: Options) throws {
    for path in [options.backup, options.json].compactMap({ $0 }) where FileManager.default.fileExists(atPath: path) {
        throw Failure("\(path) already exists")
    }
    let device = try findBlackHole()
    for scope in [kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput] {
        guard try channelCount(device, scope) == Config.channels else { throw Failure("BlackHole is not 16 in / 16 out") }
    }
    let rate = try readValue(device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))
    let format = try readValue(device, kAudioDevicePropertyStreamFormat, kAudioObjectPropertyScopeInput,
                               AudioStreamBasicDescription())
    guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
          format.mBitsPerChannel == 32, rate >= 8000 else { throw Failure("Input is not 32-bit float PCM") }

    let original = try readLayout(device)
    var labels = resolvedLabels(original)
    var target: [AudioChannelLabel]?
    if options.layout != "keep" {
        let tag = options.layout == "9.1.6" ? kAudioChannelLayoutTag_Atmos_9_1_6 : kAudioChannelLayoutTag_Atmos_7_1_4
        let wanted = padded(try tagLabels(tag))
        if wanted != labels {
            target = wanted
            labels = wanted
        }
    }
    if target != nil {
        if !options.allowRunning,
           !NSRunningApplication.runningApplications(withBundleIdentifier: Config.appBundleID).isEmpty {
            throw Failure("AudioStage is running and the layout would change. Switch it off (quit it) first, "
                + "or add --allow-running.")
        }
        guard options.backup != nil else { throw Failure("--backup FILE is required because the layout changes") }
    }
    // Before any write: a permission prompt or a TCC kill must not happen while the layout is changed.
    try requireMicrophone()

    let interrupt = Interrupt()
    let capture = Capture.allocate(seconds: options.seconds, rate: rate)
    var elapsed = 0.0
    var changedMeanwhile = false

    func record() throws {
        var procID: AudioDeviceIOProcID?
        var status = AudioDeviceCreateIOProcID(device, captureProc, capture, &procID)
        guard status == noErr, let procID else { throw Failure("Creating the IOProc failed (\(status))") }
        defer {
            AudioDeviceStop(device, procID)
            AudioDeviceDestroyIOProcID(device, procID)
        }
        let expected = try readLayout(device)
        status = AudioDeviceStart(device, procID)
        guard status == noErr else { throw Failure("Starting capture failed (\(status))") }
        print("Capturing for \(options.seconds) s...")
        let start = Date()
        _ = interrupt.sleep(Double(options.seconds))
        elapsed = Date().timeIntervalSince(start)
        changedMeanwhile = (try? readLayout(device)) != expected
    }

    func session() throws {
        if let target, let backup = options.backup {
            try original.write(to: URL(fileURLWithPath: backup), options: .withoutOverwriting)
            guard !interrupt.raised else { throw Failure("Interrupted before any change") }
            var failure: Error?
            do {
                var wanted = explicitLayout(target)
                if options.useTag {
                    // Same size as a full list: the driver may refuse a shorter one.
                    let tag = options.layout == "9.1.6" ? kAudioChannelLayoutTag_Atmos_9_1_6 : kAudioChannelLayoutTag_Atmos_7_1_4
                    wanted.withUnsafeMutableBytes { $0.storeBytes(of: tag, toByteOffset: 0, as: UInt32.self) }
                }
                try writeLayout(device, wanted)
                guard waitForLayout(device, { resolvedLabels($0) == target }) else {
                    throw Failure("The new layout did not read back")
                }
                print("Layout set to \(options.layout). Restart the Atmos track now; capture starts in \(options.settle) s.")
                if interrupt.sleep(Double(options.settle)) { try record() }
            } catch { failure = error }
            do {
                try restoreLayout(original)
                print("Original layout restored and verified.")
            } catch {
                throw Failure("\(error). THE LAYOUT IS NOT RESTORED. Run: restore --backup \(backup)"
                    + (failure.map { " (earlier error: \($0))" } ?? ""))
            }
            if let failure { throw failure }
        } else {
            print("Layout left as it is.")
            try record()
        }
    }

    defer { Capture.free(capture) }
    try session()

    if interrupt.raised { throw Failure("Interrupted; no result.") }
    let state = capture.pointee
    let blocks = state.blocks()
    guard !blocks.isEmpty else {
        throw Failure("No usable input (\(state.callbacks) callbacks, \(state.badCallbacks) with an unexpected shape)")
    }
    var report = analyse(blocks, labels: labels, extras: try extraLabels())
    report.layout = options.layout
    report.sampleRate = rate
    report.seconds = elapsed
    if report.allZero {
        report.verdict = "no data (every input sample is zero)"
        report.extra = []
    }
    show(report)
    if state.badCallbacks > 0 { print("WARNING: \(state.badCallbacks) callbacks were skipped (unexpected buffer shape).") }
    if changedMeanwhile { print("WARNING: the layout changed during capture; do not trust this result.") }
    if let path = options.json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }
    if report.allZero {
        throw Failure("All input was zero: not a measurement. Check that BlackHole 16ch is the default output, "
            + "that audio is playing, that BlackHole is not muted or at zero volume, and Microphone access.")
    }
}

func status() throws {
    let device = try findBlackHole()
    let rate = try readValue(device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))
    let layout = try readLayout(device)
    let defaultID = try readValue(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                  kAudioObjectPropertyScopeGlobal, AudioDeviceID(0))
    let defaultUID = try deviceUID(defaultID)
    print("BlackHole 16ch: ID \(device), rate \(rate) Hz")
    print("Preferred layout: tag \(word(layout, 0)), \(layout.count) bytes")
    print(describe(resolvedLabels(layout)))
    print("Default output: ID \(defaultID), UID \(defaultUID), is BlackHole: \(defaultUID == Config.blackHoleUID)")
}

func restore(_ arguments: [String]) throws {
    guard arguments.count == 2, arguments[0] == "--backup" else { throw Failure("Usage: restore --backup FILE") }
    let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
    guard data.count >= layoutHeaderSize, data.count <= 4096,
          case let count = Int(word(data, 8)),
          data.count >= layoutHeaderSize + count * layoutDescriptionSize,
          data.count <= layoutHeaderSize + max(1, count) * layoutDescriptionSize else {
        throw Failure("This is not a saved channel layout")
    }
    let interrupt = Interrupt()
    try restoreLayout(data)
    _ = interrupt
    print("Layout restored and verified.")
}

// MARK: - Self-test

/// Feeds synthetic channels through the same accumulation code as the IOProc.
func synthesize(_ signals: [[Float]], rate: Double, interleaved: Bool) -> [[Double]] {
    let n = Config.channels
    let frames = signals[0].count
    let capture = Capture.allocate(seconds: Int(Double(frames) / rate) + 1, rate: rate)
    defer { Capture.free(capture) }
    let width = interleaved ? n : 1
    let list = AudioBufferList.allocate(maximumBuffers: n / width)
    defer { free(list.unsafeMutablePointer) }
    let chunk = 512
    let storage = UnsafeMutablePointer<Float>.allocate(capacity: n * chunk)
    defer { storage.deallocate() }
    var start = 0
    while start < frames {
        let count = min(chunk, frames - start)
        for channel in 0..<n {
            for f in 0..<count {
                storage[interleaved ? f * n + channel : channel * chunk + f] = signals[channel][start + f]
            }
        }
        for b in 0..<list.count {
            list[b] = AudioBuffer(mNumberChannels: UInt32(width), mDataByteSize: UInt32(count * width * 4),
                                  mData: UnsafeMutableRawPointer(storage + b * chunk))
        }
        accumulate(capture, list.unsafePointer)
        start += count
    }
    return capture.pointee.blocks()
}

func selftest() throws {
    let tags = [("9.1.6", kAudioChannelLayoutTag_Atmos_9_1_6), ("7.1.4", kAudioChannelLayoutTag_Atmos_7_1_4)]
    for (title, tag) in tags {
        print("System channel descriptions for Atmos \(title):")
        print(describe(try tagLabels(tag)))
    }
    let labels = try tagLabels(kAudioChannelLayoutTag_Atmos_9_1_6)
    let extras = try extraLabels()
    var failures = 0
    func check(_ name: String, _ passed: Bool, _ detail: String = "") {
        print("\(passed ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
        if !passed { failures += 1 }
    }
    check("9.1.6 has 16 channels and 4 beyond 7.1.4", labels.count == 16 && extras.count == 4,
          extras.sorted().map(layoutName).joined(separator: " "))
    let bed = try tagLabels(kAudioChannelLayoutTag_Atmos_7_1_4)
    let built = explicitLayout(padded(bed))
    check("explicit layout round trip", built.count == 332 && resolvedLabels(built).count == 16
        && resolvedLabels(built).prefix(12) == ArraySlice(bed))

    let rate = 48_000.0
    let frames = 96_000
    var seed: UInt64 = 0x1234_5678_9abc_def0
    func noise(_ amplitude: Float = 0.2) -> [Float] {
        (0..<frames).map { _ in
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Float(Double(seed >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }
    guard let l = labels.firstIndex(of: kAudioChannelLabel_Left), let r = labels.firstIndex(of: kAudioChannelLabel_Right),
          let lw = labels.firstIndex(of: kAudioChannelLabel_LeftWide) else { throw Failure("Missing L, R or Lw") }

    func run(_ name: String, expect: String, _ edit: (inout [[Float]]) -> Void) {
        var signals = Array(repeating: Array(repeating: Float(0), count: frames), count: Config.channels)
        edit(&signals)
        let results = [true, false].map {
            analyse(synthesize(signals, rate: rate, interleaved: $0), labels: labels, extras: extras)
        }
        let wide = results.map { $0.extra.first { $0.label == "Lw" } }
        let detail = wide[0].map { e in
            e.verdict + (e.residualDB.map { String(format: ", unexplained %.1f dB", $0) } ?? "")
        } ?? "missing"
        check(name, wide.allSatisfy { $0?.verdict == expect }
            && results[0].channels.map(\.rmsDBFS) == results[1].channels.map(\.rmsDBFS)
            && results[0].blocks == 20, detail)
    }

    run("silence", expect: "no signal") { _ in }
    run("exact copy", expect: "copy or fixed mix") { s in
        s[l] = noise()
        s[r] = noise()
        s[lw] = s[l]
    }
    run("fixed mix of two channels", expect: "copy or fixed mix") { s in
        s[l] = noise()
        s[r] = noise()
        s[lw] = zip(s[l], s[r]).map { 0.6 * $0 + 0.3 * $1 }
    }
    run("independent noise", expect: "independent signal") { s in
        s[l] = noise()
        s[r] = noise()
        s[lw] = noise()
    }
    run("object moving between L and Lw", expect: "independent signal") { s in
        let object = noise()
        let angle = (0..<frames).map { Float($0) / Float(frames) * .pi / 2 }
        s[l] = (0..<frames).map { object[$0] * cos(angle[$0]) }
        s[lw] = (0..<frames).map { object[$0] * sin(angle[$0]) }
        s[r] = noise()
    }

    guard failures == 0 else { throw Failure("\(failures) self-test check(s) failed") }
    print("Self-test passed. No audio device was accessed.")
}

func run(_ arguments: [String]) -> Int32 {
    setvbuf(stdout, nil, _IOLBF, 0)
    let rest = Array(arguments.dropFirst())
    do {
        switch arguments.first {
        case "selftest" where rest.isEmpty: try selftest()
        case "status" where rest.isEmpty: try status()
        case "measure": try measure(try Options(rest))
        case "restore": try restore(rest)
        default:
            print("""
            Usage: atmos-layout-check selftest
                   atmos-layout-check status
                   atmos-layout-check measure --layout 9.1.6|7.1.4|keep --seconds N [--settle S] [--backup FILE] [--json FILE] [--allow-running]
                   atmos-layout-check restore --backup FILE
            """)
            return 2
        }
    } catch {
        FileHandle.standardError.write(Data("Error: \(error)\n".utf8))
        return 1
    }
    return 0
}

exit(run(Array(CommandLine.arguments.dropFirst())))
