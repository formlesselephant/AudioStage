import Testing
@testable import AudioStage

@Suite("Synthetic Music format hints") @MainActor struct MusicHintTests {
    private func build(_ id: String, _ rate: Int) -> String {
        "2026-01-01 10:00:01.000 subaq_buildCAAudioQueue: RP/\(id) sampleRate:\(rate) format:'lpcm' channelsPerFrame:6"
    }
    private func start(_ id: String, _ seconds: Int, future: Int = 0) -> String {
        "2026-01-01 10:00:0\(seconds).000 figAudioQueueStartCommon: RP/\(id) starting active audio queue hostTimeNow:100.0 + \(future)"
    }
    @Test func repeatedMusicRestartsDiscardQueuesAndBufferedLines() {
        var parser = LogStreamParser()
        for i in 0..<1000 {
            let rate = i.isMultiple(of: 2) ? 48000 : 96000
            _ = parser.consume(line: build("a", rate), recordLiveLine: true)
            _ = parser.consume(line: build("b", 192000), recordLiveLine: true)
            let current = parser.consume(line: start("a", 2), recordLiveLine: true)
            #expect(current?.sampleRate == Double(rate))
            _ = parser.consume(line: start("b", 3, future: 3), recordLiveLine: true)
            #expect(parser.liveLinesSinceStart.count == 4)
            parser.reset()
            let stale = parser.consume(line: "2026-01-01 10:00:06.000 firstFrameWillRenderForItem")
            let staleStart = parser.consume(line: start("b", 7))
            #expect(stale == nil && staleStart == nil && parser.liveLinesSinceStart.isEmpty)
            parser.reset()
        }
    }

    @Test func multichannelPCMIsNotProofOfAtmos() {
        var p = LogStreamParser()
        _ = p.consume(line: build("a", 96000))
        let f = p.consume(line: start("a", 2))
        #expect(f?.channels == 6 && f?.isAtmos == false)
    }
    @Test func lateQueueCannotOverrideNewStart() {
        var p = LogStreamParser()
        _ = p.consume(line: build("a", 96000))
        _ = p.consume(line: build("b", 48000))
        let f = p.consume(line: start("b", 4))
        #expect(f?.sampleRate == 48000)
        let late = p.consume(line: start("a", 2))
        #expect(late == nil)
    }
    @Test func repeatedImmediateStartSupersedesScheduledItem() {
        var p = LogStreamParser()
        _ = p.consume(line: build("a", 96000))
        _ = p.consume(line: build("b", 48000))
        _ = p.consume(line: start("a", 2))
        _ = p.consume(line: start("b", 3, future: 3))
        _ = p.consume(line: start("a", 4))
        let frame = p.consume(line: "2026-01-01 10:00:06.000 firstFrameWillRenderForItem")
        #expect(frame == nil)
    }
}
