import AppKit

struct MovingDisplay: Equatable {
    static let onsetRMS = powf(10, -42 / 20)
    var azimuth = 0.0, elevation = 0.0, level = 0.0, alpha = 0.0
    private var above = 0.0, below = 0.0, db = -120.0
    private var visible = false
    /// The recent direction, and the drawn one that follows it: quick to start, soft to stop.
    private var recent = Vector(0,0,1), heading = Vector(0,0,1)
    /// Fading out where it was, to appear again far away.
    private var relocating = false
    private static func direction(_ azimuth:Double,_ elevation:Double) -> Vector {
        let a = azimuth * .pi/180, e = elevation * .pi/180
        return Vector(sin(a)*cos(e),sin(e),cos(a)*cos(e))
    }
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
        if above >= 0.12 { visible=true }
        if below >= 0.7 { visible=false }
        if power >= -48 {
            db=power
            let goal=Self.direction(p.azimuth,p.elevation)
            if reduce || alpha == 0 {
                azimuth=p.azimuth;elevation=p.elevation
                recent=goal;heading=goal;relocating=false
            } else {
                recent += (goal-recent)*(1-exp(-dt/0.08))
                let aim=(recent*recent).sum()>1e-9 ? unit(recent) : goal
                if (heading*aim).sum() < cos(40 * Double.pi/180) { relocating=true }
                if !relocating {
                    heading=unit(heading+(aim-heading)*(1-exp(-dt/0.1)))
                    azimuth=atan2(heading.x,heading.z)*180 / .pi
                    elevation=asin(max(-1,min(1,heading.y)))*180 / .pi
                }
            }
        }
        let target=SoundFieldView.Loudness.level(rms:p.rms)
        level=reduce ? target : SoundFieldView.Loudness.follow(level,toward:target,dt:dt)
        let step = relocating ? -dt/0.3 : visible ? dt/0.25 : -dt/0.6
        alpha=reduce ? (visible ? 1 : 0) : share(alpha+step)
    }
}
