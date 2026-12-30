import Testing
@testable import AudioStage

struct FaultStatusTests {
    private func facts(_ change: (inout FaultFacts) -> Void) -> FaultFacts {
        var facts = FaultFacts()
        facts.running = true
        facts.pluginName = "EQ"
        change(&facts)
        return facts
    }

    @Test func eachFaultHasOneSentenceAndOneAction() {
        let table: [(String, FaultFacts, String?, PanelAction?)] = [
            ("healthy", facts { _ in }, nil, nil),
            ("crash", facts { $0.load = .plugin; $0.awaitingPlugin = true }, "EQ stopped · Muted", .reloadPlugin),
            ("output fault", facts { $0.outputFault = true }, "EQ stopped · Muted", .reloadPlugin),
            ("rejected swap", facts { $0.load = .plugin }, "EQ did not load", .reloadPlugin),
            ("missing", facts { $0.missingPlugin = true; $0.awaitingPlugin = true; $0.load = .plugin },
             "EQ is not installed · Muted", .useNoPlugin),
            ("damaged", facts { $0.issue = .invalid; $0.awaitingPlugin = true; $0.load = .plugin },
             "Plugin settings could not be read · Muted", .useNoPlugin),
            ("unreadable idle", facts { $0.issue = .failed; $0.running = false; $0.awaitingPlugin = true },
             "Plugin settings could not be read", .useNoPlugin),
            ("no device", facts { $0.issue = .unknownDevice }, "Audio did not start", .reconnect),
            ("room", facts { $0.roomFailed = true }, "Room did not load", .chooseRoom),
            ("fold", facts { $0.atmosFold = true }, "Room did not load", .chooseRoom),
            ("room stopped start", facts { $0.running = false; $0.start = .room }, "Room did not load", .chooseRoom),
            ("save state", facts { $0.issue = .saveFailed }, "Settings were not saved", .retrySave),
            ("save profile", facts { $0.profile = .write }, "Settings were not saved", .retrySave),
            ("read profile", facts { $0.profile = .read; $0.awaitingPlugin = true }, "Settings could not be read", .reconnect),
            ("airplay", facts { $0.running = false; $0.airPlayAtmos = true; $0.clockFailed = true },
             "Atmos can't play over AirPlay", .useStereo),
            ("clock", facts { $0.running = false; $0.clockFailed = true },
             "This DAC cannot run at 96, 48 or 44.1 kHz", .useStereo),
            ("capture", facts { $0.running = false; $0.start = .captureDenied },
             "Audio capture is not allowed", .openPrivacySettings),
            ("preset", facts { $0.load = .preset; $0.awaitingPlugin = true }, "Preset did not load", .reconnect),
            ("route", facts { $0.load = .route; $0.running = false }, "Audio did not start", .reconnect),
            ("start", facts { $0.running = false; $0.start = .other }, "Audio did not start", .reconnect),
            ("bypassed crash", facts { $0.bypassed = true; $0.load = .plugin; $0.awaitingPlugin = true }, nil, nil),
            ("bypassed missing", facts { $0.bypassed = true; $0.missingPlugin = true; $0.awaitingPlugin = true }, nil, nil),
            ("bypassed damaged", facts { $0.bypassed = true; $0.issue = .invalid }, nil, nil),
            ("bypassed room", facts { $0.bypassed = true; $0.roomFailed = true; $0.atmosFold = true }, nil, nil),
            ("bypassed save", facts { $0.bypassed = true; $0.issue = .saveFailed }, "Settings were not saved", .retrySave),
        ]
        for (name, facts, summary, action) in table {
            let fault = Fault.detect(facts)
            #expect(fault?.summary(muted: facts.muted) == summary, "\(name)")
            #expect(fault?.action == action, "\(name)")
        }
    }

    @Test func nothingIsRetriedThatNeedsTheUser() {
        for fault in [Fault.clock, .captureDenied, .settingsDamaged, .pluginMissing("EQ"), .presetFailed, .settingsUnread] {
            #expect(fault.retry == nil)
        }
    }

    @Test func oneAttemptThenRearmOnlyAfterLastingSuccessOrUser() {
        var retry = AutoRetry()
        let start = ContinuousClock.now
        func at(_ seconds: Int) -> ContinuousClock.Instant { start + .seconds(seconds) }
        func take(_ kind: AutoRetryKind, _ seconds: Int) -> Bool { retry.take(kind, at: at(seconds)) }
        var tries = [take(.plugin, 0), take(.plugin, 1), take(.room, 1)]
        #expect(tries == [true, false, true])
        // A plugin that crashes soon after loading must not loop, however often it happens.
        retry.healthy(at: at(2))
        retry.healthy(at: at(50))
        tries = [take(.plugin, 61), take(.plugin, 500)]
        #expect(tries == [false, false], "time spent broken is not success")
        retry.healthy(at: at(501))
        tries = [take(.plugin, 561), take(.plugin, 562)]
        #expect(tries == [true, false])
        retry.rearm()
        tries = [take(.plugin, 563)]
        #expect(tries == [true])
    }

    @Test func repeatedLayoutFailuresStopRestartingUntilTheUserActs() {
        var limit = RestartLimit()
        let start = ContinuousClock.now
        func fail(_ uid: String, _ seconds: Int) -> Bool {
            limit.failed(on: uid, at: start + .seconds(seconds))
            return limit.blocks(uid)
        }
        // Single faults far apart are still allowed to recover on their own.
        var blocked = [fail("a", 0), fail("a", 59), fail("a", 61), fail("a", 200)]
        #expect(blocked == [false, false, false, false])
        blocked = [fail("a", 201), fail("a", 202)]
        #expect(blocked == [false, true])
        #expect(!limit.blocks("b"), "another output may start")
        #expect(limit.blocks("a"), "asking about another output changes nothing")
        limit.rearm()
        #expect(!limit.blocks("a"))
    }

    @MainActor @Test func roomSelectionReportsIdleOnce() async {
        let rooms = RoomSelection()
        var idle = 0
        rooms.onIdle = { idle += 1 }
        rooms.submit {}
        let last = rooms.submit {}
        #expect(rooms.isBusy)
        await last.value
        #expect(!rooms.isBusy && idle == 1)
        rooms.submit {}
        rooms.cancel()
        #expect(!rooms.isBusy)
    }
}
