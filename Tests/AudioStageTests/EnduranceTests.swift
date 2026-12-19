import AudioToolbox
import Foundation
import Testing
@testable import AudioStage

@Suite("Offline endurance and ownership", .serialized)
struct EnduranceTests {
    private final class Marker: Sendable {
        func block(failing: Bool) -> AURenderBlock {
            { [self] flags, time, count, bus, output, pull in
                withExtendedLifetime(self) {
                    guard !failing, let pull else { return -50 }
                    return pull(flags, time, count, bus, output)
                }
            }
        }
    }

    @MainActor @Test func standbyWakeAndFaultsReleaseAllOwners() async throws {
        for batch in 0..<20 {
            weak var renderer: RealtimeRenderEngine?
            weak var coordinator: AudioPipelineCoordinator?
            weak var listener: Marker?
            do {
                let hal = RenderLifetimeTests.FakeHAL(), rt = RealtimeRenderEngine()
                let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
                renderer = rt; coordinator = pipeline
                let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))
                for i in 0..<50 {
                    let rate = [48000, 96000, 192000][(i+batch)%3]
                    let device = OutputDeviceInfo(id: 101, uid: "offline-\(i%2)", name: "Fake",
                                                  sampleRate: Double(rate), availableSampleRates: [])
                    let stale = rt.gate.session
                    let oldRevision = pipeline.routeRevision
                    let step = ["createTap", "createAggregate", "register", "start"][(batch+i)%4]
                    hal.fail = step
                    guard case .error = pipeline.start(mode: mode, explicitOutputDevice: device),
                          !hal.hasAggregate, !hal.registered, hal.currentTarget == nil else {
                        Issue.record("failed start leaked resources at \(batch):\(i) \(step)"); return
                    }
                    hal.fail = nil
                    weak var job: Marker?
                    do {
                        let marker = Marker(); job = marker
                        let done = await pipeline.transition(preserveTap: false) { [marker] in
                            withExtendedLifetime(marker) { _ = pipeline.start(mode: mode, explicitOutputDevice: device) }
                        }
                        #expect(done && pipeline.isIOProcRunning && pipeline.currentOutputDevice?.uid == device.uid)
                    }
                    #expect(job == nil)
                    let expired = await pipeline.transition(preserveTap: false, expectedRevision: oldRevision) {
                        Issue.record("stale transition committed")
                    }
                    #expect(!expired && !rt.gate.enter(stale))
                    #expect(pipeline.stopForConfiguration(preserveTap: true, keepBRIRs: true))
                    weak var blockOwner: Marker?
                    weak var room: MIMOConvolverEngine?
                    do {
                        let marker = Marker(), ir = try offlineImpulse(rate: Double(rate))
                        blockOwner = marker; room = ir
                        pipeline.setAURenderBlockWhileStopped(marker.block(failing: false))
                        pipeline.setMusicBRIREngineWhileStopped(ir)
                        pipeline.onRenderStatus { [marker] in withExtendedLifetime(marker) {} }
                        listener = marker
                        #expect(!pipeline.isAUDetached)
                    }
                    #expect(blockOwner != nil && room != nil)
                    pipeline.isTelemetryEnabled = true
                    _ = pipeline.start(mode: mode, explicitOutputDevice: device, preserveTapIfPossible: true)
                    #expect(pipeline.isIOProcRunning && pipeline.isTelemetryEnabled)
                    pipeline.isTelemetryEnabled = false
                    #expect(pipeline.detachAU())
                    #expect(pipeline.isAUDetached && !pipeline.isTelemetryEnabled)
                    _ = pipeline.start(mode: .standby, explicitOutputDevice: device)
                    #expect(room == nil && !hal.registered && hal.currentTarget == nil && !hal.hasAggregate)
                    #expect(blockOwner != nil) // only the status handler still owns it
                    pipeline.onRenderStatus {}
                    #expect(blockOwner == nil && listener == nil)
                    hal.calls.removeAll(keepingCapacity: true)
                }
                #expect(pipeline.stop())
            }
            #expect(coordinator == nil && renderer == nil)
        }
    }

    @MainActor @Test func replacedWorkersCannotConsumeNewRequests() async {
        let queue = RouteTransactions()
        for i in 0..<1000 {
            var received = [Double]()
            let rate = i.isMultiple(of: 2) ? 96000.0 : 192000.0
            queue.submit(.init(rate: 44100)) { _ in Issue.record("invalidated job ran") }
            queue.invalidate()
            weak var owner: Marker?
            do {
                let marker = Marker(); owner = marker
                queue.submit(.init(rate: 48000)) { [marker] request in
                    withExtendedLifetime(marker) { received.append(request.rate ?? 0) }
                }
                queue.submit(.init(rate: rate)) { _ in Issue.record("unexpected second worker") }
                await queue.drain()
            }
            #expect(received == [rate] && owner == nil)
        }
    }

    @Test(arguments: [false, true])
    func alternatingRoomsRetireAfterRealCallbacks(_ atmos: Bool) throws {
        let rig = BypassHistoryTests.Rig(atmos: atmos)
        let rt = rig.rt
        func set(_ room: MIMOConvolverEngine?) {
            if atmos { rt.setAtmosBRIREngine(room) } else { rt.setMusicBRIREngine(room) }
        }
        weak var active: MIMOConvolverEngine?
        do {
            let initial = try offlineImpulse(rate: 96000)
            active = initial; set(initial)
        }
        rt.configureSchedule(fixedFrames: 512); rt.gate.open()
        for j in 0..<512 { rig.x[j*rig.channels] = 0.125 }
        rig.run(40)
        for iteration in 0..<500 {
            let next = try offlineImpulse(rate: 96000, delay: iteration%2)
            if atmos { rt.beginAtmosBRIRCrossfade(to: next) } else { rt.beginMusicBRIRCrossfade(to: next) }
            var done = false
            for _ in 0..<32 {
                rig.run()
                guard abs(rig.y[1022]-0.125) < 1e-5 else {
                    Issue.record("discontinuity at \(iteration)"); return
                }
                done = atmos ? rt.isAtmosBRIRCrossfadeDone : rt.isMusicBRIRCrossfadeDone
                if done { break }
            }
            try #require(done && active != nil)
            if atmos { rt.commitAtmosBRIRCrossfade(to: next) } else { rt.commitMusicBRIRCrossfade(to: next) }
            rig.run()
            #expect(rt.collectRetiredEngines() && active == nil)
            active = next
        }
        rt.gate.close(); set(nil)
        #expect(active == nil)
    }

    @Test func repeatedAUFaultRecovery() {
        let rig = BypassHistoryTests.Rig()
        rig.rt.spatialMode = .off
        for i in 0..<512 { rig.x[2*i] = 0.125 }
        for _ in 0..<250 {
            for failing in [true, false] {
                rig.rt.gate.close()
                rig.rt.setAURenderBlock(Marker().block(failing: failing))
                rig.rt.gate.open(); rig.run(12)
                #expect(rig.rt.hasAUOutputFault == failing)
                #expect(abs(rig.y[1022] - (failing ? 0 : 0.125)) < 1e-5)
            }
        }
        rig.rt.gate.close(); rig.rt.setAURenderBlock(nil)
    }
}
