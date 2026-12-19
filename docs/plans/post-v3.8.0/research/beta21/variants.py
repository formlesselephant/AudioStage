from pathlib import Path
import sys
if not Path('.study21').is_file():
    raise SystemExit('isolated archive only')
root=Path('Sources/AudioStage/Audio')
p=root/'BRIRLibrary.swift'
s=p.read_text()
a=s.index('    private static func crossCorrelationLagAndPolarity(')
b=s.index('    /// Fractional-sample time shift',a)
f=s[a:b].replace('polarity: Float) {','polarity: Float)? {').replace('return (0.0, 1.0)','return nil')
f=f.replace('        let halfBase =', '''        let span = min(winLen,baseFFT)
        let bound = Int((sampleRate * 0.0015).rounded())
        func onset(_ v:[Float]) -> Int? {
            let maximum=abs(v[indexOfAbsMax(v)])
            guard maximum > 1e-8 else { return nil }
            return v.firstIndex { abs($0) >= maximum * 0.05 }
        }
        guard let a=onset(ref), let b=onset(target), abs(a-b)<=bound else { return nil }
        let offset=max(a,b)+bound >= span ? max(0,min(a,b)-2*bound) : 0
        guard max(a,b) < offset+span else {return nil}
        let halfBase =''').replace('for i in 0..<min(winLen, baseFFT) { time[i] = src[i] }','for i in 0..<min(span,src.count-offset) { time[i] = src[offset+i] }')
f=f.replace('        let polarity: Float =','''        guard bestVal > 0, abs(bestLagOS) < maxLagOS else { return nil }
        var aa=0.0, bb=0.0, ab=0.0
        for k in minBin...maxBin {
            let angle=2*Double.pi*Double(k)*Double(bestLagOS)/Double(osFFT)
            aa += Double(rRe[k])*Double(rRe[k])+Double(rIm[k])*Double(rIm[k])
            bb += Double(tRe[k])*Double(tRe[k])+Double(tIm[k])*Double(tIm[k])
            ab += Double(csRe[k])*cos(angle)-Double(csIm[k])*sin(angle)
        }
        guard aa>0, bb>0, (allowPolarityFlip ? abs(ab) : ab) >= 0.6*sqrt(aa*bb) else {return nil}
        let polarity: Float =''')
if sys.argv[1]=='B':
    f=f.replace('guard aa>0, bb>0, (allowPolarityFlip ? abs(ab) : ab) >= 0.6*sqrt(aa*bb) else {return nil}', '''guard aa>0, bb>0, ab.isFinite else {return nil}
        if allowPolarityFlip {
            // Different speakers: test arrival consistency rather than a shared spectral shape.
            let expected = Double(a-b)
            guard abs(Double(bestLagOS)/8-expected) < sampleRate*0.0005 else {return nil}
        } else if ab < 0.6*sqrt(aa*bb) {return nil}''')
f=f.replace('        guard aa>0','''        if allowPolarityFlip && aa>0 && bb>0 {
            print("D",Int(sampleRate),a,b,bestLagOS,ab/sqrt(aa*bb))
        }
        guard aa>0''')
s=s[:a]+f+s[b:]
for var,flag in [('(lagLR, _)','false'),('(cShift, polarity)','true')]:
    s=s.replace('let '+var+' = crossCorrelation','guard let '+var+' = crossCorrelation').replace('allowPolarityFlip: '+flag+'\n        )','allowPolarityFlip: '+flag+'\n        ) else { return (cToL,cToR) }')
p.write_text(s)
p=root/'MIMOConvolverEngine.swift'
s=p.read_text().replace('let allowSurround = format.hasSurroundChannels','''let allowSurround = format.hasSurroundChannels
        let sides = activeSpeakers[3] && activeSpeakers[4]
        let rears = activeSpeakers[5] && activeSpeakers[6]''')
for name,available in [('Side','sides'),('Rear','rears')]:
    s=s.replace('target'+name+'Gain = wideEnvelopment ?', 'target'+name+'Gain = !'+available+' ? 0 : wideEnvelopment ?')
s=s.replace('if allowSurround && modeRaw == 3 { targetMask','if targetSideGain > 0 { targetMask').replace('if allowSurround && (modeRaw == 2 || modeRaw == 3) { targetMask','if targetRearGain > 0 { targetMask')
p.write_text(s)
