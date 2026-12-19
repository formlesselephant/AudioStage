"""Instrument only a disposable 6ee81f9 archive. Default delay -1 = original path."""
from pathlib import Path
if not Path('.isolated').is_file() or Path('.git').exists():
    raise SystemExit('use run.sh')
rig = Path('docs/plans/post-v3.8.0/research/alpha30/Study.swift').read_text().split('final class Unit')[0]
Path('Rig.swift').write_text(rig)
p = Path('Sources/AudioStage/Audio/MIMOConvolverEngine.swift')
s = p.read_text()
def patch(a,b):
    global s
    assert s.count(a)==1, a
    s=s.replace(a,b)
patch('    let blockSize: Int', '''    static nonisolated(unsafe) var experimentBlock = 0 // single-threaded fixture only
    var delay = -1, debt = 0, previews = 0, validBlocks = Int.max
    func setStudyLFE(_ n: Int) { lfeDelay.configure(delaySamples: n) }
    func start(_ d: Int) {
        delay = d
        fifoOutAvailable = d
        lfeDelay.configure(delaySamples: d) // fixture direct delay = 0
    }
    func invalidate() {
        // Skip stale FDL slots instead of clearing all spectra. Only used with
        // zero acoustic pre-delay and synthetic Atmos input, not a full DSP reset.
        validBlocks = 1; debt = 0; fifoInCount = 0; fifoSpeakerMask = 0
        fifoOutRead = 0; fifoOutAvailable = delay
        fifoOutL.update(repeating: 0, count: delay); fifoOutR.update(repeating: 0, count: delay)
        for k in 0..<Self.speakerCount {
            fdlDecayCountdown[k] = 0
            prevInputs[k].update(repeating: 0, count: blockSize)
        }
        lfeZ1 = 0; lfeZ2 = 0; lfeDelay.reset()
    }
    let blockSize: Int''')
patch('let block = (prepared.sampleRate', 'let block = Self.experimentBlock != 0 ? Self.experimentBlock : (prepared.sampleRate')
patch('} else if fifoSpeakerMask &', '} else if delay >= 0 || fifoSpeakerMask &')
patch('                let writePos =', '''                // Previously emitted prefix is not queued a second time.
                let writePos =''')
patch('                fifoOutAvailable += blockSize', '''                fifoOutAvailable += blockSize
                if debt != 0 {
                    precondition(fifoOutAvailable == blockSize)
                    fifoOutRead = (fifoOutRead + debt) % fifoOutCap
                    fifoOutAvailable -= debt; debt = 0
                }
                precondition(fifoOutAvailable <= fifoOutCap)''')
patch('        if produced < frames {', '''        if delay >= 0 && produced < frames {
            // Only a partial final partition is missing. Its future suffix cannot
            // influence the causal prefix. Reuse current FDL head without committing.
            let need = frames - produced
            precondition(debt + need <= fifoInCount)
            for k in 0..<Self.speakerCount where activeSpeakers[k] {
                (fifoIn[k] + fifoInCount).update(repeating: 0, count: blockSize - fifoInCount)
            }
            processExactBlock(sampleOffset: 0, useFIFOInputs: true, activeMask: fifoSpeakerMask,
                              outL: fifoBlockOutL, outR: fifoBlockOutR, commit: false)
            (destLeft + produced).update(from: fifoBlockOutL + debt, count: need)
            (destRight + produced).update(from: fifoBlockOutR + debt, count: need)
            debt += need; previews += 1
            return
        }
        if produced < frames {''')
patch('        outR: UnsafeMutablePointer<Float>\n    ) {\n        let len', '        outR: UnsafeMutablePointer<Float>, commit: Bool = true\n    ) {\n        let len')
patch('            prevInputs[k].update(from: srcPtr, count: blockSize)', '            if commit { prevInputs[k].update(from: srcPtr, count: blockSize) }')
patch('            for p in 0..<numPartitions {\n                var slot', '            for p in 0..<min(numPartitions, validBlocks) {\n                var slot')
patch('            if (activeMask & (1 << k)) == 0 {', '            if commit && (activeMask & (1 << k)) == 0 {')
patch('        fdlHead += 1', '''        guard commit else { return }
        if validBlocks < numPartitions { validBlocks += 1 }
        fdlHead += 1''')
# validBlocks counts the current slot plus committed history.
p.write_text(s)
