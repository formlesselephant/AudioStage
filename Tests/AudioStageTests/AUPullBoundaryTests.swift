import AudioToolbox
import Testing
@testable import AudioStage

@Suite("AU input pull window") struct AUPullBoundaryTests {
    // Prime a longer slice, then exercise a five-frame slice starting at sample 8.
    // The second slice is +/-[1, 2, 3, 4, 5]/16; the old tail is +/-0.75.
    private func render(_ check: @escaping AURenderBlock) -> Bool {
        let rt = RealtimeRenderEngine()
        rt.setSampleRate(48_000)
        rt.isActive = true
        var calls = 0
        rt.setAURenderBlock { flags, time, count, bus, output, pull in
            calls += 1
            #expect(time.pointee.mSampleTime == (calls == 1 ? 0 : 8))
            if count == 8 { return pull?(flags, time, count, bus, output) ?? -1 }
            return check(flags, time, count, bus, output, pull)
        }
        let input = UnsafeMutablePointer<Float>.allocate(capacity: 16)
        let output = UnsafeMutablePointer<Float>.allocate(capacity: 16)
        defer { input.deallocate(); output.deallocate() }
        for n in [8, 5] {
            for i in 0..<n {
                input[2*i] = n == 8 ? 0.75 : Float(i + 1) / 16
                input[2*i+1] = -input[2*i]
            }
            var time = AudioTimeStamp()
            var source = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(n * 8), mData: input))
            var dest = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(n * 8), mData: output))
            _ = rt.processIO(inNow: &time, inInputData: &source, outOutputData: &dest)
        }
        #expect(calls == 2)
        return rt.hasAUOutputFault
    }

    @Test func splitCopyAndRepeatedBorrowUseAbsoluteSampleTime() {
        let fault = render { flags, time, _, bus, output, pull in
            guard let pull else { return -1 }
            let b = AudioBufferList.allocate(maximumBuffers: 2)
            defer { b.unsafeMutablePointer.deallocate() }
            let planes = UnsafeMutableAudioBufferListPointer(output)
            for offset in [0, 3, 3, 1] {
                var t = time.pointee
                t.mSampleTime += Double(offset)
                let n = offset == 0 ? 3 : 2
                for ch in 0..<2 {
                    b[ch] = AudioBuffer(mNumberChannels: 1, mDataByteSize: offset == 3 ? 0 : UInt32(n * 4),
                                        mData: offset == 3 ? nil : planes[ch].mData)
                }
                let status = pull(flags, &t, AUAudioFrameCount(n), bus, b.unsafeMutablePointer)
                guard status == noErr else { return status }
                for ch in 0..<2 {
                    #expect(b[ch].mDataByteSize == UInt32(n * 4))
                    guard let p = b[ch].mData?.assumingMemoryBound(to: Float.self) else { return -1 }
                    for i in 0..<n {
                        let expected = Float(offset + i + 1) / 16 * (ch == 0 ? 1 : -1)
                        #expect(p[i] == expected)
                    }
                }
            }
            return noErr
        }
        #expect(!fault)
    }

    @Test func borrowedPlanesAreNotWritableScratchForAnotherSlice() {
        let fault = render { flags, time, _, bus, _, pull in
            guard let pull else { return -1 }
            let b = AudioBufferList.allocate(maximumBuffers: 2)
            defer { b.unsafeMutablePointer.deallocate() }
            for ch in 0..<2 { b[ch] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil) }
            guard pull(flags, time, 2, bus, b.unsafeMutablePointer) == noErr,
                  let first = b[0].mData?.assumingMemoryBound(to: Float.self) else { return -1 }
            let repeated = pull(flags, time, 2, bus, b.unsafeMutablePointer)
            #expect(repeated == noErr)
            var t = time.pointee
            t.mSampleTime += 3
            let status = pull(flags, &t, 2, bus, b.unsafeMutablePointer)
            #expect(status != noErr)
            #expect(first[0] == 0.0625 && first[1] == 0.125)
            return noErr
        }
        #expect(fault)
    }

    @Test func offsetCopyRespectsInterleavedCapacity() {
        let fault = render { flags, time, _, bus, _, pull in
            guard let pull else { return -1 }
            var t = time.pointee
            t.mSampleTime += 3
            let p = UnsafeMutablePointer<Float>.allocate(capacity: 5)
            defer { p.deallocate() }
            p.initialize(repeating: 9, count: 5)
            var b = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: 16, mData: p))
            let status = pull(flags, &t, 2, bus, &b)
            #expect(status == noErr)
            #expect(p[0] == 0.25 && p[1] == -0.25 && p[2] == 0.3125 && p[3] == -0.3125)
            #expect(p[4] == 9)
            p.update(repeating: 9, count: 5)
            b.mBuffers.mDataByteSize = 15
            let short = pull(flags, &t, 2, bus, &b)
            #expect(short != noErr)
            #expect(b.mBuffers.mDataByteSize == 15)
            #expect(UnsafeBufferPointer(start: p, count: 5).allSatisfy { $0 == 9 })
            return noErr // A plugin ignoring a failed pull must not publish its output.
        }
        #expect(fault)
    }

    @Test func overlappingPlanesCannotOverwriteOneAnother() {
        let fault = render { flags, time, _, bus, output, pull in
            guard let pull, let base = output.pointee.mBuffers.mData else { return -1 }
            let b = AudioBufferList.allocate(maximumBuffers: 2)
            defer { b.unsafeMutablePointer.deallocate() }
            for delta in [0, 4] {
                b[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: base)
                b[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: base.advanced(by: delta))
                let status = pull(flags, time, 2, bus, b.unsafeMutablePointer)
                #expect(status != noErr)
                let data = base.assumingMemoryBound(to: Float.self)
                #expect(data[0] == 0 && data[1] == 0 && data[2] == 0)
            }
            return noErr
        }
        #expect(fault)
    }

    @Test func shortRightPlaneCannotPartiallyWriteEitherPlane() {
        let fault = render { flags, time, _, bus, output, pull in
            guard let pull else { return -1 }
            let b = AudioBufferList.allocate(maximumBuffers: 2)
            defer { b.unsafeMutablePointer.deallocate() }
            // Both actual allocations are large enough even on the unfixed host.
            let planes = UnsafeMutableAudioBufferListPointer(output)
            b[0] = planes[0]; b[1] = planes[1]
            b[1].mDataByteSize = 7
            let status = pull(flags, time, 2, bus, b.unsafeMutablePointer)
            #expect(status != noErr)
            #expect(b[0].mDataByteSize == 20 && b[1].mDataByteSize == 7)
            for ch in 0..<2 {
                let p = planes[ch].mData!.assumingMemoryBound(to: Float.self)
                #expect(p[0] == 0 && p[1] == 0)
            }
            return noErr
        }
        #expect(fault)
    }

    @Test func invalidTimeOrOverpullCannotBorrowOldTail() {
        let fault = render { flags, time, _, bus, _, pull in
            guard let pull else { return -1 }
            let b = AudioBufferList.allocate(maximumBuffers: 2)
            defer { b.unsafeMutablePointer.deallocate() }
            let cases: [(Double, AUAudioFrameCount)] = [
                (0, 6), (4, 2), (-1, 1), (0.5, 1), (.nan, 1), (.infinity, 1), (0, .max)
            ]
            for (offset, count) in cases {
                var t = time.pointee
                t.mSampleTime += offset
                for ch in 0..<2 { b[ch] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil) }
                let status = pull(flags, &t, count, bus, b.unsafeMutablePointer)
                #expect(status != noErr)
                #expect(b[0].mData == nil && b[1].mData == nil)
                #expect(b[0].mDataByteSize == 0 && b[1].mDataByteSize == 0)
            }
            return noErr
        }
        #expect(fault)
    }
}
