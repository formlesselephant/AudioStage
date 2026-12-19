from pathlib import Path
import subprocess,sys
assert Path('.study21').is_file()
p=Path('Sources/AudioStage/Audio/BRIRLibrary.swift');s=p.read_text()
subprocess.run([sys.executable,'docs/plans/post-v3.8.0/research/beta21/variants.py','B'],check=True)
b=p.read_text()
def cut(src,x,y):
    i=src.index(x);return src[i:src.index(y,i)]
cal=cut(b,'    static func calibrateCenterChannel','    private static func indexOfAbsMax')
f=cut(b,'    private static func crossCorrelationLagAndPolarity','    /// Fractional-sample time shift')
f=f[:f.index('        if allowPolarityFlip && aa>0')]+f[f.index('        guard aa>0'):]
shift=cut(s,'    private static func fractionalShiftFFT','    // MARK: - Global Pink').replace('private static func','static func').replace('fractionalShiftFFT','linearShift').replace('n && fftSize < 131_072','n + Int(ceil(abs(shiftSamples))) + 128 && fftSize < 1_048_576')
gain=cut(s,'    static func computeFrontBroadbandAutoLevelGain','    // MARK: - Canonical').replace('computeFrontBroadbandAutoLevelGain','wholeGain').replace('65_536','524_288')
extra=shift+gain
for name in ['B','C','D']:
    c=cal.replace('calibrateCenterChannel','center'+name).replace('crossCorrelationLagAndPolarity','lag'+name)
    g=f.replace('crossCorrelationLagAndPolarity','lag'+name)
    if name!='B':
        g=g.replace('allowPolarityFlip: Bool','allowPolarityFlip: Bool, short: Bool = false').replace('let offset=max(a,b)+bound >= span ? max(0,min(a,b)-2*bound) : 0','''let offset=max(a,b)+bound >= span ? max(0,min(a,b)-2*bound) : 0
        let stop = short ? min(span, max(a,b)-offset+Int(sampleRate*0.002)) : span''').replace('min(span,src.count-offset)','min(stop,src.count-offset)').replace('        return (Double(bestLagOS)', '''        if !short {
            guard let early=lagNAME(ref:ref,target:target,sampleRate:sampleRate,allowPolarityFlip:allowPolarityFlip,short:true),
                  early.polarity == polarity,
                  abs(early.lagSamples-Double(bestLagOS)/8) < sampleRate*0.00015 else {return nil}
        }
        return (Double(bestLagOS)'''.replace('NAME',name))
    if name=='D':
        c=c.replace('fractionalShiftFFT','linearShift').replace('sampleRate: Double\n','sampleRate: Double, padded: Bool = false\n').replace('        let directPeakL =','''        if !padded && (abs(cToL[0])>1e-8 || abs(cToR[0])>1e-8) {
            let z=[Float](repeating:0,count:Int(sr*0.002))
            let pair=centerD(flToL:z+flToL,flToR:z+flToR,frToL:z+frToL,frToR:z+frToR,cToL:z+cToL,cToR:z+cToR,sampleRate:sr,padded:true)
            return (Array(pair.0.dropFirst(z.count)),Array(pair.1.dropFirst(z.count)))
        }
        let directPeakL =''')
    if name=='C':
        extra+=c.replace('centerC','centerF').replace('fractionalShiftFFT','linearShift')
    if name=='D':
        extra+=c.replace('centerD','centerE').replace('linearShift','fractionalShiftFFT')
        extra+=c.replace('centerD','centerH').replace('if !padded && (abs(cToL[0])>1e-8 || abs(cToR[0])>1e-8)', '''if !padded && max(abs(cToL[0]),abs(cToR[0])) > max(1e-8,0.05*max(abs(cToL[indexOfAbsMax(cToL)]),abs(cToR[indexOfAbsMax(cToR)])))''')
    extra+=c+g
s=s.replace('private static func fractionalShiftFFT','static func fractionalShiftFFT')
a=s.index('            let calibrated = Self.calibrateCenterChannel(');e=s.index('            preparedChannels[4] = calibrated.cToL',a)
s=s[:e]+'''            let candidates=compare(preparedChannels,targetSR)+split(preparedChannels,targetSR)
            let errors=candidates.map { error($0,(calibrated.0,calibrated.1)) }
            print("R",preset.filename.replacingOccurrences(of:" ",with:""),Int(targetSR),maxLen,errors.map(fmt).joined(separator:" "))
'''+s[e:]
p.write_text(s+'\nextension BRIRLibrary {\n'+extra+'\n}\n')
