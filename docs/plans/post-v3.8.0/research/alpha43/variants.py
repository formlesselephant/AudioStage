"""Isolated, non-realtime study code. Never patch the working tree."""
from pathlib import Path
if not Path('.isolated').is_file() or Path('.git').exists():
    raise SystemExit('use run.sh')
rig = Path('docs/plans/post-v3.8.0/research/alpha30/Study.swift').read_text().split('final class Unit')[0]
rig = rig.replace('func render()', 'func render(empty: Bool = false)').replace('UInt32(n*c*4)', 'UInt32(empty ? 0 : n*c*4)').replace('outOutputData:&b)', 'outOutputData:&b,session:rt.gate.session)')
assert 'session:rt.gate.session' in rig
hal = Path('Tests/AudioStageTests/RenderLifetimeTests.swift').read_text().split('    private let device =')[0].split('@MainActor final class FakeHAL')[1]
Path('Rig.swift').write_text(rig+'\n@MainActor final class FakeHAL'+hal.replace('#expect(', 'precondition('))
base = Path('Sources/AudioStage/Audio')
p = base/'AudioPipelineCoordinator.swift'
s = p.read_text()
# Keep the real 28 x 5 ms loop and ordering; feed a virtual clock instead of sleeping.
a = s.index('    private func waitForMasterFadeOut()')
b = s.index('    /// Synchronous stops',a)
part = s[a:b]
assert part.count('try? await Task.sleep(for: .milliseconds(5))') == 1
p.write_text(s[:a]+'    var tick: () -> Void = {}\n'+part.replace('try? await Task.sleep(for: .milliseconds(5))','tick()')+s[b:])
p = base/'RealtimeRenderEngine.swift'
s = p.read_text()
def patch(a,b):
    global s
    assert s.count(a)==1,a
    s=s.replace(a,b)
patch('    private var wetProgress: Float = 1.0','''    private var wetProgress: Float = 1.0
    var studyMode = 0, knownDelay = 0, prime = 0
    var aligned: Bool { studyMode == 3 || studyMode == 4 }
    var reference = [SIMD2<Float>](repeating:.zero,count:8192)
    var ring = [SIMD2<Float>](repeating:.zero,count:8192), cursor = 0
    func edge(_ t: Float, _ width: Float) -> Float {
        Self.raisedCosine(max(0,min(1,0.5 + (t-0.5)*35/width)))
    }''')
patch('        var renderedLeft: UnsafePointer<Float> = UnsafePointer(inLeft)', '''        if aligned {
            for i in 0..<frames {
                reference[i] = ring[cursor]
                ring[cursor] = SIMD2(inLeft[i],inRight[i]); cursor = (cursor+1)%knownDelay
            }
        }
        var renderedLeft: UnsafePointer<Float> = UnsafePointer(inLeft)''')
patch('                    if resumePriming > 0 && wProg == 0 {','''                    if studyMode >= 4 && prime > 0 && wProg == 0 {
                        prime -= 1; gWet = 0
                    } else if resumePriming > 0 && wProg == 0 {''')
patch('                        outLeft[frame] = inLeft[frame] * gDry + wetL * gWet\n                        outRight[frame] = inRight[frame] * gDry + wetR * gWet','''                        let a: Float, b: Float
                        switch studyMode {
                        case 1: a = edge(wProg,8); b = 1-a
                        case 2: a = edge(wProg-2.0/35,4); b = edge(1-wProg-2.0/35,4)
                        default: a = gWet; b = gDry
                        }
                        let x = aligned ? reference[frame] : SIMD2(inLeft[frame],inRight[frame])
                        outLeft[frame] = x.x * b + wetL * a
                        outRight[frame] = x.y * b + wetR * a''')
patch('            resumePriming = graphDelay','''            if studyMode >= 4 { prime = knownDelay }
            resumePriming = graphDelay''')
patch('                let l = renderedLeft[i], r = renderedRight[i]','''                let l = aligned && !needsProcessedChain ? reference[i].x : renderedLeft[i]
                let r = aligned && !needsProcessedChain ? reference[i].y : renderedRight[i]''')
p.write_text(s)
