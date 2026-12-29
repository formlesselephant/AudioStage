import Foundation

/// In Atmos the default output is BlackHole, so macOS still tracks the ears of Apple headphones
/// but pauses nobody. coreaudiod logs each change; the pause and play are sent from here.
enum EarCommand: Int32 {
    case play = 0, pause = 1
}

struct EarPauseState {
    private var ears: Int?
    /// How many ears were in before our pause. Nil while we owe no play.
    private var owed: Int?

    /// The number of ears in (1 = in, 2 = out, 3 = in case), from a coreaudiod status line.
    static func earsIn(_ line: String) -> Int? {
        guard let match = line.firstMatch(of: /mInEarStatus set for mAudioObjectID \d+\. Primary: (\d+), Secondary: (\d+)/)
        else { return nil }
        return [match.1, match.2].count { $0 == "1" }
    }

    mutating func update(ears new: Int, isPlaying: Bool) -> EarCommand? {
        // Only changes are logged, so the first line can be the removal itself: sound was
        // playing, so both are taken to have been in. Otherwise it is just the baseline.
        let previous = ears ?? (isPlaying ? 2 : new)
        ears = new
        if new < previous, isPlaying {
            owed = max(owed ?? 0, previous)
            return .pause
        }
        if let before = owed, new >= before {
            owed = nil
            return .play
        }
        return nil
    }
}

/// Private, so it is looked up at run time. Without it the feature does nothing.
enum MediaRemote {
    private typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool

    static func send(_ command: EarCommand) {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let symbol = dlsym(library, "MRMediaRemoteSendCommand") else { return }
        _ = unsafeBitCast(symbol, to: Send.self)(command.rawValue, nil)
    }
}

@MainActor
final class EarPauseObserver {
    private let process = ProcessHolder()
    private let output: () -> String?
    private let isPlaying: () -> Bool
    private let send: (EarCommand) -> Void
    private var state = EarPauseState()
    /// The output being watched. Another one starts over.
    private var watched: String?
    private var generation = 0

    init(output: @escaping () -> String?, isPlaying: @escaping () -> Bool,
         send: @escaping (EarCommand) -> Void = MediaRemote.send) {
        self.output = output
        self.isPlaying = isPlaying
        self.send = send
    }

    deinit {
        process.terminateImmediately()
    }

    /// Starts, stops or starts over to match the current output. Cheap when nothing changed.
    func update() {
        let target = output()
        guard target != watched else { return }
        stop()
        guard let target else { return }
        let current = generation
        let started = process.start(
            executablePath: "/usr/bin/log",
            arguments: ["stream", "--style", "compact", "--predicate",
                        #"process == "coreaudiod" AND subsystem == "com.apple.bluetooth" AND category == "BTAudio" AND eventMessage CONTAINS "mInEarStatus set""#],
            onLine: { [weak self] line in
                Task { @MainActor [weak self] in self?.handle(line, generation: current) }
            },
            onUnexpectedExit: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == current else { return }
                    self.stop() // The next update starts it again.
                }
            }
        )
        if started { watched = target }
    }

    func stop() {
        generation += 1
        watched = nil
        state = EarPauseState()
        process.terminateImmediately()
    }

    private func handle(_ line: String, generation: Int) {
        guard generation == self.generation else { return }
        guard output() == watched else { stop(); return }
        guard let ears = EarPauseState.earsIn(line),
              let command = state.update(ears: ears, isPlaying: isPlaying()) else { return }
        send(command)
    }
}
