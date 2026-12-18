"""Offline only. Generate disposable processIO variants next to an unmodified git archive."""
from pathlib import Path
import sys
if not Path('.isolated-study').is_file():
    raise SystemExit('Run via run.sh in a fresh git archive only')
mode=sys.argv[1]
assert mode in ['base','A','B','C','plus']
file=Path('Sources/AudioStage/Audio/RealtimeRenderEngine.swift')
s=file.read_text()
def sub(before,after):
    global s
    assert s.count(before)==1,before
    s=s.replace(before,after)
if mode in ('A','B','plus'):
    sub('let targetWet: Float = bypassedFlag', 'let finalLimit = '+('true' if mode=='A' else 'isDiscreteAtmos')+'\n        let targetWet: Float = bypassedFlag')
    start=s.index('                    var wetL: Float = 0.0')
    end=s.index('                }\n                wetProgress = wProg',start)
    block=s[start:end]
    gain=block[block.index('                        let gWet:'):block.index('                        outLeft[frame] = inLeft')]
    # Keep the normal Wet loop unchanged; submit the *mixed* pair to its limiter during fades.
    s=s[:start]+'''                    if finalLimit && !isSteadyWet {
'''+gain+'''                        let l = inLeft[frame] * gDry + rawWetL * gWet
                        let r = inRight[frame] * gDry + rawWetR * gWet
                        peakLimiter.processSample(inLeft: l, inRight: r,
                            outLeft: &outLeft[frame], outRight: &outRight[frame],
                            minGainApplied: &callbackMinLimiterGain, clipped: &didClipInCallback)
                        continue
                    }
'''+s[start:]
    sub('            peakLimiter.reset()', '''            if finalLimit {
                for i in 0..<frames {
                    peakLimiter.processSample(inLeft: inLeft[i], inRight: inRight[i],
                        outLeft: &outLeft[i], outRight: &outRight[i],
                        minGainApplied: &callbackMinLimiterGain, clipped: &didClipInCallback)
                }
                renderedLeft = UnsafePointer(outLeft); renderedRight = UnsafePointer(outRight)
            } else { peakLimiter.reset() }''')
if mode=='C':
    sub('    private let peakLimiter = LookaheadPeakLimiter()', '    private let studyDry = LookaheadPeakLimiter()\n    private let peakLimiter = LookaheadPeakLimiter()')
    sub('        peakLimiter.configure(sampleRate: sr)', '        studyDry.configure(sampleRate: sr)\n        peakLimiter.configure(sampleRate: sr)')
    sub('if isDiscreteAtmos && wantDryReference {','if isDiscreteAtmos {')
    sub('        let targetOutputGain = Float(bitPattern:', '''        if isDiscreteAtmos {
            var gr: Float = 1, clip = false
            for i in 0..<frames {
                let l = inLeft[i], r = inRight[i]
                studyDry.processSample(inLeft:l, inRight:r, outLeft:&inLeft[i], outRight:&inRight[i], minGainApplied:&gr, clipped:&clip)
            }
        }
        let targetOutputGain = Float(bitPattern:''')
if mode in ('B','C','plus'):
    sub('        let targetWet: Float = bypassedFlag', '''        if !isDiscreteAtmos {
            for i in 0..<frames {
                if !inLeft[i].isFinite { inLeft[i] = 0 }
                if !inRight[i].isFinite { inRight[i] = 0 }
            }
        }
        let targetWet: Float = bypassedFlag''')
if mode == 'plus':
    # Fault isolation only. Not a proposed recovery envelope.
    marker='            if hasCh2To11Activity {'
    sub(marker,'            for i in 0..<frames {\n'+''.join(f'                if !discreteCh{c}[i].isFinite {{ discreteCh{c}[i] = 0 }}\n' for c in range(12))+'            }\n'+marker)
    sub('                let status = renderBlock(','''                outLeft.update(repeating:0,count:frames); outRight.update(repeating:0,count:frames)
                let status = renderBlock(''')
    sub('                if status == noErr,','''                if status == noErr, auOutputBufferList.unsafeMutablePointer.pointee.mNumberBuffers == 2,
                   auOutputBufferList[0].mDataByteSize >= byteSize, auOutputBufferList[1].mDataByteSize >= byteSize,''')
    sub('                    postAURight = UnsafePointer(outRData.assumingMemoryBound(to: Float.self))\n                }','''                    postAURight = UnsafePointer(outRData.assumingMemoryBound(to: Float.self))
                } else {
                    outLeft.update(repeating:0,count:frames); outRight.update(repeating:0,count:frames)
                    postAULeft = UnsafePointer(outLeft); postAURight = UnsafePointer(outRight)
                }''')
Path(mode+'.swift').write_text(s)
# Fault variant only: skip real system mixer creation to exercise hrtfValid == false.
h=Path('Sources/AudioStage/Audio/Discrete71HRTFEngine.swift').read_text()
assert h.count('try createAndInitializeMixer(sampleRate: self.sampleRate)') == 1
Path(mode+'HRTF.swift').write_text(h.replace('try createAndInitializeMixer(sampleRate: self.sampleRate)','// No mixer in the fault fixture'))
