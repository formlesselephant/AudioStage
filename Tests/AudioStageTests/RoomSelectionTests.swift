import Testing
@testable import AudioStage

@MainActor struct RoomSelectionTests {
    @Test func offIsNotAnImplicitEnable() {
        for surround in [false, true] {
            #expect(RoomSelection.mode(.off, hasSurround: surround) == .off)
        }
        #expect(RoomSelection.mode(.surround714, hasSurround: false) == .nearfield)
        #expect(RoomSelection.mode(.surround714, hasSurround: true) == .surround714)
    }

    @Test func reversalWaitsForPublishedFadeAndReconcilesBothChains() async {
        let rooms = RoomSelection()
        var music = "A", atmos = "old"
        var finish: CheckedContinuation<Void, Never>?
        let published = AsyncStream<Void>.makeStream()
        let first = rooms.submit {
            await withCheckedContinuation { continuation in
                finish = continuation
                published.continuation.yield(())
            }
            // A published fade must finish even if its initiating request was cancelled.
            music = "B"
            atmos = "new"
        }
        for await _ in published.stream { break }
        var observed: String?
        let last = rooms.submit {
            observed = music
            if music != "A" { music = "A" }
            if atmos != "new" { atmos = "new" }
        }
        await Task.yield()
        finish?.resume()
        await first.value
        await last.value
        #expect(observed == "B")
        #expect(music == "A")
        #expect(atmos == "new")
    }

    @Test func cancelledQueuedRequestDoesNotRun() async {
        let rooms = RoomSelection()
        var committed = false
        let pending = rooms.submit { committed = true }
        rooms.cancel()
        await pending.value
        #expect(!committed)
    }
}
