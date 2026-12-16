import AppKit
import Foundation

struct AppleMusicTrackFormat: Sendable, Equatable {
    let sampleRate: Double
    let channels: Int
    let formatID: String
    let isAtmos: Bool
}

/// Lightweight, on-demand macOS unified log observer calibrated for macOS 27 Apple Music.
/// - Filters inside `logd` at default log level (no --level info/debug) for near-zero CPU.
/// - Replays recent logs from the active `Music.app` PID on startup (`log show --last 20m`)
///   so launching mid-song or right as `Music.app` opens never misses the current or
///   pre-buffered gapless track format.
/// - Auto-heals if `/usr/bin/log stream` terminates unexpectedly (e.g. `logd` restart).
/// - Tracks gapless pre-buffered AudioQueues by Render Pipeline ID (`RP/...`) using log
///   timestamps rather than wall-clock time.
@MainActor
final class AppleMusicStreamObserver {
    var onTrackFormatDetected: (AppleMusicTrackFormat) -> Void = { _ in }

    private let processBox = ProcessHolder()
    private var parser = LogStreamParser()
    private var bootstrapTask: Task<Void, Never>?
    private var restartTask: Task<Void, Never>?
    private var consecutiveUnexpectedExits: Int = 0

    private(set) var isRunning: Bool = false

    deinit {
        processBox.terminateImmediately()
    }

    func start() {
        guard !isRunning else { return }

        restartTask?.cancel()
        restartTask = nil
        parser.reset()
        bootstrapTask?.cancel()
        bootstrapTask = nil

        let musicPID = Self.currentMusicPID()
        let streamPredicate = Self.makePredicate(processID: nil)

        let started = processBox.start(
            executablePath: "/usr/bin/log",
            arguments: ["stream", "--style", "compact", "--predicate", streamPredicate],
            onLine: { [weak self] line in
                Task { @MainActor [weak self] in
                    self?.handleLiveLine(line)
                }
            },
            onUnexpectedExit: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleUnexpectedStreamExit()
                }
            }
        )
        isRunning = started
        guard started else { return }

        if let pid = musicPID {
            let bootstrapPredicate = Self.makePredicate(processID: pid)
            bootstrapTask = Task { @MainActor [weak self] in
                let historicalLines = await Self.fetchRecentHistoryLines(predicate: bootstrapPredicate)
                guard let self, self.isRunning, !Task.isCancelled else { return }
                self.bootstrapTask = nil
                self.applyBootstrapHistory(historicalLines)
            }
        }
    }

    func stop() {
        restartTask?.cancel()
        restartTask = nil
        bootstrapTask?.cancel()
        bootstrapTask = nil
        consecutiveUnexpectedExits = 0
        processBox.terminateImmediately()
        parser.reset()
        isRunning = false
    }

    private func handleUnexpectedStreamExit() {
        guard isRunning else { return }
        isRunning = false
        bootstrapTask?.cancel()
        bootstrapTask = nil

        consecutiveUnexpectedExits += 1
        guard consecutiveUnexpectedExits <= 5 else { return }

        let delaySeconds = min(10, consecutiveUnexpectedExits * 2)
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delaySeconds))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.start()
        }
    }

    private func applyBootstrapHistory(_ historicalLines: [String]) {
        guard !historicalLines.isEmpty else { return }

        let bufferedLiveLines = parser.liveLinesSinceStart
        var freshParser = LogStreamParser()
        var latestDetected: AppleMusicTrackFormat?

        for line in historicalLines {
            if let format = freshParser.consume(line: line, recordLiveLine: false) {
                latestDetected = format
            }
        }

        let lastHistoryTimestamp = freshParser.lastProcessedTimestamp
        for line in bufferedLiveLines {
            if let ts = LogStreamParser.parseLogTimestamp(from: line),
               let lastHist = lastHistoryTimestamp,
               ts <= lastHist
            {
                continue
            }
            if let format = freshParser.consume(line: line, recordLiveLine: false) {
                latestDetected = format
            }
        }

        parser = freshParser
        if let latestDetected {
            onTrackFormatDetected(latestDetected)
        }
    }

    private func handleLiveLine(_ line: String) {
        guard isRunning else { return }
        consecutiveUnexpectedExits = 0
        if let detected = parser.consume(line: line, recordLiveLine: bootstrapTask != nil) {
            onTrackFormatDetected(detected)
        }
    }

    private static func currentMusicPID() -> pid_t? {
        NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == AudioPipelineCoordinator.appleMusicBundleID })?
            .processIdentifier
    }

    private nonisolated static func makePredicate(processID: pid_t?) -> String {
        let processFilter = processID.map { "processID == \($0)" } ?? #"process == "Music""#
        return """
        \(processFilter) AND (\
        (subsystem == "com.apple.coremedia" AND (eventMessage CONTAINS "subaq_buildCAAudioQueue:" OR eventMessage CONTAINS "figAudioQueueStartCommon:")) \
        OR (subsystem == "com.apple.amp.mediaplaybackcore" AND eventMessage CONTAINS "firstFrameWillRenderForItem")\
        )
        """
    }

    private final class BootstrapProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var pipe: Pipe?
        private var cancelled = false

        func set(_ proc: Process, pipe: Pipe) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { return false }
            self.process = proc
            self.pipe = pipe
            return true
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let proc = process
            let outPipe = pipe
            process = nil
            pipe = nil
            lock.unlock()

            try? outPipe?.fileHandleForReading.close()
            if let proc, proc.isRunning {
                proc.terminate()
            }
        }

        func clear() {
            lock.lock()
            process = nil
            pipe = nil
            lock.unlock()
        }
    }

    private nonisolated static func fetchRecentHistoryLines(predicate: String) async -> [String] {
        let box = BootstrapProcessBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
                    proc.arguments = ["show", "--last", "20m", "--style", "compact", "--predicate", predicate]

                    let pipe = Pipe()
                    proc.standardOutput = pipe
                    proc.standardError = FileHandle.nullDevice

                    guard box.set(proc, pipe: pipe) else {
                        continuation.resume(returning: [])
                        return
                    }

                    do {
                        try proc.run()
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        proc.waitUntilExit()
                        box.clear()
                        let text = String(data: data, encoding: .utf8) ?? ""
                        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                        continuation.resume(returning: lines)
                    } catch {
                        box.clear()
                        continuation.resume(returning: [])
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}

// MARK: - Background Process & Line Buffer Helper (nonisolated)

private final class ProcessHolder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.formlesselephant.AudioStage.log-stream")
    private var process: Process?
    private var pipe: Pipe?
    private var lineBuffer = Data()
    private var intentionalStop = false

    func start(
        executablePath: String,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void,
        onUnexpectedExit: @escaping @Sendable () -> Void
    ) -> Bool {
        terminateImmediately()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments

        let stdoutPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = FileHandle.nullDevice

        let handle = stdoutPipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] fileHandle in
            let chunk = fileHandle.availableData
            guard !chunk.isEmpty else {
                fileHandle.readabilityHandler = nil
                return
            }
            guard let holder = self else { return }
            holder.queue.async {
                holder.appendAndEmitLines(chunk, onLine: onLine)
            }
        }

        proc.terminationHandler = { [weak self] terminatedProc in
            guard let holder = self else { return }
            let shouldNotify: Bool = holder.queue.sync {
                guard holder.process === terminatedProc else { return false }
                let wasIntentional = holder.intentionalStop
                holder.process = nil
                holder.pipe?.fileHandleForReading.readabilityHandler = nil
                holder.pipe = nil
                holder.lineBuffer.removeAll(keepingCapacity: false)
                return !wasIntentional
            }
            if shouldNotify {
                onUnexpectedExit()
            }
        }

        do {
            try proc.run()
            queue.sync {
                self.intentionalStop = false
                self.process = proc
                self.pipe = stdoutPipe
                self.lineBuffer.removeAll(keepingCapacity: false)
            }
            return true
        } catch {
            handle.readabilityHandler = nil
            proc.terminationHandler = nil
            return false
        }
    }

    func terminateImmediately() {
        let (proc, outPipe): (Process?, Pipe?) = queue.sync {
            self.intentionalStop = true
            let p = self.process
            let o = self.pipe
            self.process = nil
            self.pipe = nil
            self.lineBuffer.removeAll(keepingCapacity: false)
            return (p, o)
        }

        outPipe?.fileHandleForReading.readabilityHandler = nil
        try? outPipe?.fileHandleForReading.close()

        if let proc {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
            }
        }
    }

    private func appendAndEmitLines(_ chunk: Data, onLine: @escaping @Sendable (String) -> Void) {
        lineBuffer.append(chunk)
        let newline: UInt8 = 0x0A
        var cursor = lineBuffer.startIndex
        while let nlIndex = lineBuffer[cursor...].firstIndex(of: newline) {
            if nlIndex > cursor,
               let line = String(data: lineBuffer[cursor..<nlIndex], encoding: .utf8),
               !line.isEmpty
            {
                onLine(line)
            }
            cursor = lineBuffer.index(after: nlIndex)
        }
        if cursor == lineBuffer.endIndex {
            lineBuffer.removeAll(keepingCapacity: true)
        } else if cursor > lineBuffer.startIndex {
            lineBuffer.removeSubrange(lineBuffer.startIndex..<cursor)
        }
        if lineBuffer.count > 65_536 {
            lineBuffer.removeAll(keepingCapacity: false)
        }
    }
}

// MARK: - macOS 27 Apple Music Log Parser

@MainActor
struct LogStreamParser {
    private static let atmosCodecIDs: Set<String> = [
        "qc+3", "ec+3", "ec-3", "ac-3", "qac3", "apac"
    ]

    private static let pipelineRegex = try! NSRegularExpression(pattern: #"RP/[A-Za-z0-9._-]+"#)
    private static let sampleRateRegex = try! NSRegularExpression(pattern: #"sampleRate:(\d+(?:\.\d+)?)"#)
    private static let formatIDRegex = try! NSRegularExpression(pattern: #"format:'([^']+)'"#)
    private static let channelsRegex = try! NSRegularExpression(pattern: #"channelsPerFrame:(\d+)"#)
    private static let futureDeltaRegex = try! NSRegularExpression(pattern: #"hostTimeNow:[0-9.]+\s*\+\s*([0-9.]+)"#)

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private var pipelineFormats: [String: AppleMusicTrackFormat] = [:]
    private var pipelineOrder: [String] = []
    private var activePipelineID: String?
    private var scheduledNextPipelineID: String?
    private var lastEmittedFormat: AppleMusicTrackFormat?
    private var lastImmediateEmitTimestamp: TimeInterval?

    private(set) var lastProcessedTimestamp: TimeInterval?
    private(set) var liveLinesSinceStart: [String] = []

    mutating func reset() {
        pipelineFormats.removeAll()
        pipelineOrder.removeAll()
        activePipelineID = nil
        scheduledNextPipelineID = nil
        lastEmittedFormat = nil
        lastImmediateEmitTimestamp = nil
        lastProcessedTimestamp = nil
        liveLinesSinceStart.removeAll()
    }

    mutating func consume(line: String, recordLiveLine: Bool = false) -> AppleMusicTrackFormat? {
        if recordLiveLine, liveLinesSinceStart.count < 256 {
            liveLinesSinceStart.append(line)
        }

        let logTimestamp = Self.parseLogTimestamp(from: line)
        if let logTimestamp {
            lastProcessedTimestamp = logTimestamp
        }

        if line.contains("subaq_buildCAAudioQueue:") {
            parseBuildAudioQueue(line)
            return nil
        }

        if line.contains("figAudioQueueStartCommon:"), line.contains("starting active audio queue") {
            return parseStartAudioQueue(line, logTimestamp: logTimestamp)
        }

        if line.contains("firstFrameWillRenderForItem") {
            return handleFirstFrameWillRender(logTimestamp: logTimestamp)
        }

        return nil
    }

    private mutating func parseBuildAudioQueue(_ line: String) {
        guard let pipelineID = Self.firstMatch(in: line, regex: Self.pipelineRegex),
              let rateStr = Self.firstGroup(in: line, regex: Self.sampleRateRegex),
              let sampleRate = Double(rateStr),
              sampleRate >= 8_000, sampleRate <= 768_000
        else {
            return
        }

        let formatID = Self.firstGroup(in: line, regex: Self.formatIDRegex) ?? "unknown"
        let channels: Int
        if let chStr = Self.firstGroup(in: line, regex: Self.channelsRegex), let ch = Int(chStr) {
            channels = ch
        } else if let existing = pipelineFormats[pipelineID] {
            channels = existing.channels
        } else {
            channels = Self.atmosCodecIDs.contains(formatID.lowercased()) ? 16 : 2
        }

        let isAtmos = Self.atmosCodecIDs.contains(formatID.lowercased()) || channels > 2
        let format = AppleMusicTrackFormat(
            sampleRate: sampleRate,
            channels: channels,
            formatID: formatID,
            isAtmos: isAtmos
        )

        pipelineFormats[pipelineID] = format
        pipelineOrder.removeAll(where: { $0 == pipelineID })
        pipelineOrder.append(pipelineID)
        while pipelineOrder.count > 24 {
            let oldest = pipelineOrder.removeFirst()
            pipelineFormats.removeValue(forKey: oldest)
        }
    }

    private mutating func parseStartAudioQueue(_ line: String, logTimestamp: TimeInterval?) -> AppleMusicTrackFormat? {
        guard let pipelineID = Self.firstMatch(in: line, regex: Self.pipelineRegex),
              let format = pipelineFormats[pipelineID]
        else {
            return nil
        }

        let isFutureScheduled: Bool
        if let deltaStr = Self.firstGroup(in: line, regex: Self.futureDeltaRegex),
           let deltaSeconds = Double(deltaStr),
           deltaSeconds > 1.0
        {
            isFutureScheduled = true
        } else {
            isFutureScheduled = false
        }

        if isFutureScheduled {
            scheduledNextPipelineID = pipelineID
            return nil
        }

        if activePipelineID != pipelineID {
            activePipelineID = pipelineID
            scheduledNextPipelineID = nil
        }
        lastImmediateEmitTimestamp = logTimestamp ?? Date().timeIntervalSince1970
        lastEmittedFormat = format
        return format
    }

    private mutating func handleFirstFrameWillRender(logTimestamp: TimeInterval?) -> AppleMusicTrackFormat? {
        let nowTS = logTimestamp ?? Date().timeIntervalSince1970
        if let lastTS = lastImmediateEmitTimestamp, abs(nowTS - lastTS) < 0.75 {
            return nil
        }

        guard let nextID = scheduledNextPipelineID,
              let format = pipelineFormats[nextID]
        else {
            return nil
        }

        activePipelineID = nextID
        scheduledNextPipelineID = nil
        lastImmediateEmitTimestamp = nowTS
        lastEmittedFormat = format
        return format
    }

    static func parseLogTimestamp(from line: String) -> TimeInterval? {
        guard line.count >= 23 else { return nil }
        let prefix = String(line.prefix(23))
        return timestampFormatter.date(from: prefix)?.timeIntervalSince1970
    }

    private static func firstMatch(in text: String, regex: NSRegularExpression) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let swiftRange = Range(match.range, in: text)
        else {
            return nil
        }
        return String(text[swiftRange])
    }

    private static func firstGroup(in text: String, regex: NSRegularExpression) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }
        return String(text[swiftRange])
    }
}
