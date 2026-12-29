import Testing
@testable import AudioStage

@Suite("Ear detection pause in Atmos") struct EarPauseTests {
    @Test func parsesCoreAudioLines() {
        func line(_ a: Int, _ b: Int) -> String {
            "2026-12-29 10:00:00.000 Df coreaudiod[1:2] [com.apple.bluetooth:BTAudio] Accessory mInEarStatus set for mAudioObjectID 1073. Primary: \(a), Secondary: \(b)"
        }
        #expect(EarPauseState.earsIn(line(1, 1)) == 2)
        #expect(EarPauseState.earsIn(line(1, 2)) == 1)
        #expect(EarPauseState.earsIn(line(3, 1)) == 1)
        #expect(EarPauseState.earsIn(line(2, 3)) == 0)
        // The header of `log stream` repeats the predicate.
        #expect(EarPauseState.earsIn(#"Filtering the log data using "composedMessage CONTAINS "mInEarStatus set"""#) == nil)
    }

    @Test func pausesOnRemovalAndPlaysWhenAllAreBack() {
        var state = EarPauseState()
        let r1 = state.update(ears: 2, isPlaying: true)
        #expect(r1 == nil)
        let r2 = state.update(ears: 1, isPlaying: true)
        #expect(r2 == .pause)
        let r3 = state.update(ears: 0, isPlaying: false)
        #expect(r3 == nil)
        let r4 = state.update(ears: 1, isPlaying: false)
        #expect(r4 == nil)
        let r5 = state.update(ears: 2, isPlaying: false)
        #expect(r5 == .play)
        let r6 = state.update(ears: 2, isPlaying: false)
        #expect(r6 == nil)
    }

    @Test func neverPlaysWhatItDidNotPause() {
        var state = EarPauseState()
        let r7 = state.update(ears: 2, isPlaying: false)
        #expect(r7 == nil)
        let r8 = state.update(ears: 0, isPlaying: false)
        #expect(r8 == nil)
        let r9 = state.update(ears: 2, isPlaying: false)
        #expect(r9 == nil)
    }

    @Test func firstLineCanBeTheRemovalItself() {
        var playing = EarPauseState()
        let r10 = playing.update(ears: 1, isPlaying: true)
        #expect(r10 == .pause)
        let r11 = playing.update(ears: 2, isPlaying: false)
        #expect(r11 == .play)
        var silent = EarPauseState()
        let r12 = silent.update(ears: 1, isPlaying: false)
        #expect(r12 == nil)
        let r13 = silent.update(ears: 2, isPlaying: false)
        #expect(r13 == nil)
    }

    @Test func oneEarListenerResumesWithThatEar() {
        var state = EarPauseState()
        let r14 = state.update(ears: 1, isPlaying: false)
        #expect(r14 == nil)
        let r15 = state.update(ears: 0, isPlaying: true)
        #expect(r15 == .pause)
        let r16 = state.update(ears: 1, isPlaying: false)
        #expect(r16 == .play)
    }
}
