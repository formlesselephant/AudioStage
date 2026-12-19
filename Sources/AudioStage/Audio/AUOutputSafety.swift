import AudioToolbox

/// Only the control plane can touch an AU's transient state. The render callback
/// owns its pre-captured block, never this interface or a parameter snapshot.
protocol AUTransientOwner: AnyObject {
    @MainActor func resetRenderHistory()
}

extension AUAudioUnit: AUTransientOwner {
    @MainActor func resetRenderHistory() {
        if renderResourcesAllocated { reset() }
    }
}

/// Single IOProc reader. Keep only the last pair, never replay a buffer or substitute
/// the uncalibrated input when the selected AU fails. No AU calls or allocation here.
struct AUOutputSafety {
    private var lastL: Float = 0
    private var lastR: Float = 0
    private var lost = false
    private var ramp = 0
    private var downFrames = 48
    private var upFrames = 240

    mutating func reset(rate: Double) {
        self = Self()
        downFrames = max(1, Int(rate * 0.001))
        upFrames = max(1, Int(rate * 0.005))
    }

    mutating func discardHistory() {
        lastL = 0; lastR = 0; lost = false; ramp = 0
    }

    @inline(__always) static func valid(_ abl: UnsafeMutableAudioBufferListPointer,
                                      _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                                      bytes: UInt32) -> Bool {
        // The host supplies two distinct non-nil planes. Reject replacement pointers
        // before dereferencing any plugin-controlled address or reported length.
        abl.unsafeMutablePointer.pointee.mNumberBuffers == 2 &&
            abl[0].mNumberChannels == 1 && abl[1].mNumberChannels == 1 &&
            abl[0].mData == UnsafeMutableRawPointer(l) && abl[1].mData == UnsafeMutableRawPointer(r) &&
            abl[0].mDataByteSize == bytes && abl[1].mDataByteSize == bytes
    }

    @inline(__always) mutating func finish(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                                          frames: Int, valid: Bool) -> Bool {
        var ok = valid
        if ok {
            for i in 0..<frames where !l[i].isFinite || !r[i].isFinite { ok = false; break }
        }
        if !ok {
            if !lost { ramp = downFrames; lost = true }
            for i in 0..<frames {
                if ramp > 0 { ramp -= 1 }
                let gain = Float(ramp) / Float(downFrames)
                l[i] = lastL * gain
                r[i] = lastR * gain
            }
            return false
        }
        if lost { ramp = upFrames; lost = false }
        for i in 0..<min(ramp, frames) {
            ramp -= 1
            let gain = 1 - Float(ramp) / Float(upFrames)
            l[i] *= gain; r[i] *= gain
        }
        lastL = l[frames - 1]; lastR = r[frames - 1]
        return true
    }
}
