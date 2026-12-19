import AVFoundation
import Foundation

func check(_ dir: URL) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".caf")
    defer { try? FileManager.default.removeItem(at:url) }
    for sr in [44100,48000,96000,192000] {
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
        let q = try prepare(url,dir,"Cinema - ASH Hall.wav",1,false)
        let flip = try prepare(url,dir,"Cinema - ASH Hall.wav",1,true)
        precondition(q.a == flip.b && q.b == flip.a && q.a != q.b && q.a.count == 3*sr)
        let delta = abs(level(q.a,sr)-level(q.b,sr))
        precondition(delta<0.001 && q.a.first == .zero && q.b.last == .zero)
        let feed = Feed(q)
        var peak: Float = 0
        for i in 0..<(q.a.count*2) {
            if i%719==0 { feed.select(i%2==0) }
            let x = feed.next(), a = q.a[i%q.a.count], b = q.b[i%q.a.count]
            for j in 0...1 {
                precondition(x[j]>=min(a[j],b[j])-1e-6 && x[j]<=max(a[j],b[j])+1e-6)
                peak = max(peak,abs(x[j]))
            }
        }
        precondition(peak<0.5013)
        let initial = Feed(q,initialB:true)
        for j in 0..<sr/3 { precondition(initial.next()==q.b[j]) }
        initial.fadeOut()
        for _ in 0..<sr/30 { _ = initial.next() }
        for _ in 0..<1024 { precondition(initial.next() == .zero) }
        print(sr,"level difference",delta,"peak",peak)
        do { _ = try prepare(url,dir,"Cinema - ASH Hall.wav",10,false); fatalError() } catch ABError.range {}
    }
    for bad: Float in [0,.infinity,.nan] {
        let x = [Stereo](repeating:Stereo(repeating:bad),count:48000)
        do { _ = try match(x,x,48000,false); fatalError() } catch ABError.signal {}
    }
    for path in CommandLine.arguments.dropFirst(2) {
        for room in ["Cinema - ASH Hall.wav","Cinema - ASH Wide.wav"] {
            let q = try prepare(URL(fileURLWithPath:path),dir,room,45,false)
            let a = level(q.a,q.rate), b = level(q.b,q.rate)
            precondition(abs(a-b)<0.001 && max(a,b) < -22.99)
            let feed = Feed(q)
            var peak: Float = 0, jump: Float = 0
            for i in q.a.indices {
                if i%(q.rate/2)==0 { feed.select(i%q.rate==0) }
                let x = feed.next()
                let t = Float(i%q.rate), ramp = Float(q.rate)*0.025
                let mix = min(1,max(0,min((t+1)/ramp,(Float(q.rate/2)-t-1)/ramp+1)))
                let expected = q.a[i]*(1-mix)+q.b[i]*mix
                peak = max(peak,abs(x.x),abs(x.y)); jump = max(jump,abs(x.x-expected.x),abs(x.y-expected.y))
            }
            precondition(peak<=0.50001 && jump<0.0001)
            print(room,q.rate,"matched",a,b,"peak",peak,"fade error",jump)
        }
    }
    print("offline checks passed")
}
