import CoreAudio
import Testing
@testable import AudioStage

@Suite struct FirstMirrorMuteTests {
    private struct Write: Equatable {
        let control: OutputControl
        let value: Float
    }

    private final class Endpoint: OutputControlIO {
        let id: AudioDeviceID
        let identity: String
        let scalarWritable: Bool
        var scalar: Float = 0.5
        var mute: Float = 0
        var replaced = false
        var failMuteRead = false
        var rejectMuteWrite = false
        var ignoreMuteWrite = false
        private(set) var writes: [Write] = []

        init(_ id: AudioDeviceID, _ identity: String, scalarWritable: Bool) {
            self.id = id
            self.identity = identity
            self.scalarWritable = scalarWritable
        }

        var controls: OutputControls { OutputControls(id: id, uid: identity, io: self) }

        func uid(_ device: AudioDeviceID) -> String? {
            device == id ? (replaced ? "replacement" : identity) : nil
        }

        func has(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            device == id && element == 0
        }

        func writable(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Bool {
            has(device, control, element) && (control == .mute || scalarWritable)
        }

        func read(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32) -> Float? {
            guard has(device, control, element) else { return nil }
            if control == .mute { return failMuteRead ? nil : mute }
            return scalar
        }

        func write(_ device: AudioDeviceID, _ control: OutputControl, _ element: UInt32, _ value: Float) -> Bool {
            writes.append(Write(control: control, value: value))
            guard writable(device, control, element) else { return false }
            if control == .mute {
                guard !rejectMuteWrite else { return false }
                if !ignoreMuteWrite { mute = value }
            } else {
                scalar = value
            }
            return true
        }
    }

    @Test(arguments: [true, false])
    func firstMuteIsWrittenOnceWithoutSeed(protecting: Bool) {
        let physical = Endpoint(11, "physical", scalarWritable: false)
        let virtual = Endpoint(22, "virtual", scalarWritable: true)
        var mirror = VolumeMirror()
        virtual.scalar = 1
        virtual.mute = 1
        let expected = [Write(control: .mute, value: 1)]

        for _ in 0..<2 {
            mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
            #expect(physical.mute == 1)
            #expect(physical.writes == expected)
        }
        #expect(physical.scalar == 0.5)
        #expect(virtual.writes.isEmpty)
    }

    @Test(arguments: [true, false])
    func invalidEndpointsAndUnverifiedWritesDoNotConsumeMute(protecting: Bool) {
        let physical = Endpoint(11, "physical", scalarWritable: false)
        let virtual = Endpoint(22, "virtual", scalarWritable: true)
        var mirror = VolumeMirror()
        virtual.mute = 1

        for endpoint in [physical, virtual] {
            endpoint.replaced = true
            mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
            endpoint.replaced = false
            #expect(physical.writes.isEmpty)
        }
        for endpoint in [physical, virtual] {
            endpoint.failMuteRead = true
            mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
            endpoint.failMuteRead = false
            #expect(physical.writes.isEmpty)
        }
        #expect(physical.mute == 0)

        let mute = Write(control: .mute, value: 1)
        physical.rejectMuteWrite = true
        mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
        #expect(physical.writes == [mute])
        #expect(physical.mute == 0)

        physical.rejectMuteWrite = false
        physical.ignoreMuteWrite = true
        mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
        #expect(physical.writes == [mute, mute])
        #expect(physical.mute == 0)

        physical.ignoreMuteWrite = false
        mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
        #expect(physical.writes == [mute, mute, mute])
        #expect(physical.mute == 1)
    }

    @Test(arguments: [true, false])
    func firstNonMuteDoesNotUnmuteOrRaise(protecting: Bool) {
        let physical = Endpoint(11, "physical", scalarWritable: true)
        let virtual = Endpoint(22, "virtual", scalarWritable: true)
        var mirror = VolumeMirror()
        physical.mute = 1
        virtual.scalar = 1

        mirror.changed(.mute, from: virtual.controls, to: physical.controls, protecting: protecting)
        mirror.changed(.volume, from: virtual.controls, to: physical.controls, protecting: protecting)
        #expect(physical.writes.isEmpty)
        #expect(physical.mute == 1)
        #expect(physical.scalar == 0.5)
    }

    @Test func seededMirrorStillAcceptsNormalChanges() {
        let physical = Endpoint(11, "physical", scalarWritable: true)
        let virtual = Endpoint(22, "virtual", scalarWritable: true)
        var mirror = VolumeMirror()
        physical.mute = 1
        let seeded = mirror.seed(from: physical.controls, to: virtual.controls)
        #expect(seeded)
        #expect(virtual.mute == 1)

        virtual.mute = 0
        mirror.changed(.mute, from: virtual.controls, to: physical.controls)
        #expect(physical.mute == 0)
        #expect(physical.scalar == 0.5)

        virtual.scalar = 0.75
        mirror.changed(.volume, from: virtual.controls, to: physical.controls)
        #expect(physical.scalar == 0.75)
        #expect(physical.writes == [Write(control: .mute, value: 0), Write(control: .volume, value: 0.75)])
    }
}
