import AVFoundation
import Foundation

private func permutations() throws {
    let on = [Stereo](repeating:Stereo(0.1,0),count:48000)
    let off = [Stereo](repeating:Stereo(0,0.3),count:48000)
    let base = try match(on,off,48000,Focus.allCases)
    // Distinct input levels catch both a mislabeled Current and mixing after normalization.
    precondition(base.reveal == "A = 25%   ·   B = 50%   ·   C = Off")
    precondition(abs(base.a[0].y/base.a[0].x-9)<1e-5 && base.c[0].x==0 && abs(base.b[0].y/base.b[0].x-3)<1e-5)
    let ref: [Focus:[Stereo]] = [.quarter:base.a,.half:base.b,.off:base.c]
    var seen = Set<String>()
    for a in Focus.allCases { for b in Focus.allCases where a != b {
        let c = Focus.allCases.first{$0 != a && $0 != b}!
        let q = try match(on,off,48000,[a,b,c])
        precondition(q.a == ref[a] && q.b == ref[b] && q.c == ref[c])
        precondition(q.reveal == "A = \(a.rawValue)   ·   B = \(b.rawValue)   ·   C = \(c.rawValue)")
        seen.insert(q.reveal)
    }}
    precondition(seen.count == 6)
    // Rapid A→B→C, compare every frame with an independent linear ramp from the last mix.
    let feed = Feed(base)
    var last = base.a[0]
    for (index,span) in [(1,300),(2,500),(0,1500),(2,1200),(1,1250),(0,1200)] {
        let from = last, end = [base.a[0],base.b[0],base.c[0]][index]
        feed.select(index)
        for k in 1...span {
            let t = min(1,Float(k)/1200), expected = from*(1-t)+end*t
            last = feed.next()
            precondition(abs(last.x-expected.x)<0.00001 && abs(last.y-expected.y)<0.00001)
        }
        if span>=1200 { precondition(last==end) }
    }
    var spikes = [Stereo](repeating:.zero,count:48000); spikes[500] = Stereo(4,-4)
    let limited = try match(spikes,off,48000,Focus.allCases)
    for signal in [limited.a,limited.b,limited.c] {
        precondition(signal.allSatisfy { max(abs($0.x),abs($0.y))<=0.50001 })
        precondition(abs(level(signal,48000)-level(limited.c,48000))<0.001)
    }
    do { _ = try match(on,off,48000,[.quarter,.quarter,.off]); fatalError() } catch ABError.signal {}
}
func check(_ dir: URL) throws {
    try permutations()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".caf")
    defer { try? FileManager.default.removeItem(at:url) }
    for sr in [44100,48000,88200,96000,176400,192000] {
        let f = AVAudioFormat(standardFormatWithSampleRate:Double(sr),channels:2)!
        let b = AVAudioPCMBuffer(pcmFormat:f,frameCapacity:AVAudioFrameCount(sr*4))!
        b.frameLength = b.frameCapacity
        let p = b.floatChannelData!
        for i in 0..<Int(b.frameLength) {
            let x = Double(i)*2*Double.pi/Double(sr)
            let m = 0.25*sin(997*x)+0.22*cos(4051*x)
            p[0][i] = Float(m+0.12*sin(617*x)); p[1][i] = Float(m-0.12*sin(617*x))
        }
        var settings = f.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        do { let file = try AVAudioFile(forWriting:url,settings:settings); try file.write(from:b) }
        let q = try prepare(url,dir,"Cinema - ASH Hall.wav",1,Focus.allCases)
        let flip = try prepare(url,dir,"Cinema - ASH Hall.wav",1,[.half,.quarter,.off])
        precondition(q.a == flip.b && q.b == flip.a && q.c == flip.c && q.a != q.b && q.b != q.c && q.a.count == 3*sr)
        let levels = [q.a,q.b,q.c].map{level($0,sr)}
        let delta = levels.max()!-levels.min()!
        precondition(delta<0.001 && [q.a,q.b,q.c].allSatisfy{$0.first == .zero && $0.last == .zero})
        let feed = Feed(q)
        var peak: Float = 0
        for i in 0..<(q.a.count*2) {
            if i%719==0 { feed.select((i/719)%3) }
            let x = feed.next(), a = q.a[i%q.a.count], b = q.b[i%q.a.count], c = q.c[i%q.a.count]
            for j in 0...1 {
                precondition(x[j]>=min(a[j],b[j],c[j])-1e-6 && x[j]<=max(a[j],b[j],c[j])+1e-6)
                peak = max(peak,abs(x[j]))
            }
        }
        precondition(peak<0.5013)
        for (index,samples) in [q.a,q.b,q.c].enumerated() {
            let initial = Feed(q,initial:index)
            for j in 0..<sr/3 { precondition(initial.next()==samples[j]) }
            initial.fadeOut()
            for _ in 0..<sr/30 { _ = initial.next() }
            for _ in 0..<1024 { precondition(initial.next() == .zero) }
        }
        print(sr,"level difference",delta,"peak",peak)
        do { _ = try prepare(url,dir,"Cinema - ASH Hall.wav",10); fatalError() } catch ABError.range {}
    }
    for bad: Float in [0,.infinity,.nan] {
        let x = [Stereo](repeating:Stereo(repeating:bad),count:48000)
        do { _ = try match(x,x,48000,Focus.allCases); fatalError() } catch ABError.signal {}
    }
    for path in CommandLine.arguments.dropFirst(2) {
        for room in ["Cinema - ASH Hall.wav","Cinema - ASH Wide.wav"] {
            let q = try prepare(URL(fileURLWithPath:path),dir,room,45,Focus.allCases)
            let signals = [q.a,q.b,q.c], levels = signals.map{level($0,q.rate)}
            precondition(levels.max()!-levels.min()!<0.001 && levels.max()! < -22.99)
            let feed = Feed(q), interval = q.rate/2, ramp = Float((Double(q.rate)*0.025).rounded())
            var peak: Float = 0, error: Float = 0
            for i in q.a.indices {
                let k = (i/interval)%3
                if i%interval==0 { feed.select((k+1)%3) }
                let x = feed.next(), mix = min(1,Float(i%interval+1)/ramp)
                let expected = signals[k][i]*(1-mix)+signals[(k+1)%3][i]*mix
                peak = max(peak,abs(x.x),abs(x.y)); error = max(error,abs(x.x-expected.x),abs(x.y-expected.y))
            }
            precondition(peak<=0.50001 && error<0.0001)
            print(room,q.rate,"matched",levels,"peak",peak,"fade error",error)
        }
    }
    print("offline checks passed")
}
