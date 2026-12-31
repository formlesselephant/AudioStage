import AppKit

struct MovingDisplay: Equatable {
    static let onsetRMS = powf(10, -42 / 20)
    var azimuth = 0.0, elevation = 0.0, level = 0.0, alpha = 0.0
    private var above = 0.0, below = 0.0, db = -120.0
    private var visible = false
    var position: Vector {
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        return Vector(0.78*sin(a)*cos(e),RoomGeometry.ear+0.7*sin(e),0.78*cos(a)*cos(e))
    }
    func top(_ g:TopGeometry) -> CGPoint { g.point(azimuth:azimuth,reach:0.8*cos(elevation * .pi/180)) }
    var hint: String {
        let side = azimuth < 0 ? "left" : "right"
        let value = String(Int(db.rounded())).replacingOccurrences(of:"-",with:"−")
        return "Moving speaker · \(Int(abs(azimuth).rounded()))° \(side), \(Int(elevation.rounded()))° up · \(value) dB"
    }
    mutating func update(_ p:MovingPoint,dt:Double,reduce:Bool) {
        let power = 20*log10(max(1e-6,Double(p.rms)))
        above = p.rms > Self.onsetRMS ? above+dt : 0; below = power < -48 ? below+dt : 0
        if above >= 0.08 { visible=true }
        if below >= 0.3 { visible=false }
        let turn = (p.azimuth-azimuth).remainder(dividingBy:360)
        let old = elevation * .pi/180, new = p.elevation * .pi/180
        let jump = sin(old)*sin(new)+cos(old)*cos(new)*cos(turn * .pi/180) < cos(40 * Double.pi/180)
        if jump && alpha>0 && !reduce && power >= -48 {
            alpha=max(0,alpha-dt/0.25);return
        }
        if power >= -48 {
            let k = reduce || alpha == 0 ? 1 : 1-exp(-dt/0.1)
            azimuth=(azimuth+turn*k).remainder(dividingBy:360);elevation+=(p.elevation-elevation)*k
            db=power
        }
        let target=SoundFieldView.Loudness.level(rms:p.rms)
        level=reduce ? target : SoundFieldView.Loudness.follow(level,toward:target,dt:dt)
        alpha=reduce ? (visible ? 1 : 0) : share(alpha+(visible ? dt/0.12 : -dt/0.25))
    }
}
