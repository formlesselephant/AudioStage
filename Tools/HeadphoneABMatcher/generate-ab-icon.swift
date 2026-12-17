import AppKit
import CoreGraphics

// Generates Tools/HeadphoneABMatcher/AppIcon.icns matching AudioStage's signature
// coral-red gradient (#FC5C74 -> #FA233B) with a 100% pure solid white centered
// headphone + A|B 3-bar EQ glyph so macOS Dark/Clear Glass IconServices cleanly
// segments the foreground and renders identical obsidian-dark styling to AudioStage.app.

let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let iconsetDir = scriptDir.appendingPathComponent(".HeadphoneABMatcher.iconset", isDirectory: true)
let icnsPath = scriptDir.appendingPathComponent("AppIcon.icns")

try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconsetDir) }

func renderAppIcon(pixelSize: Int) -> Data {
    let size = CGFloat(pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()

    // Exact macOS HIG icon canvas padding (824/1024 squircle, identical to AudioStage)
    let inset = size * (100.0 / 1024.0)
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // Subtle macOS icon drop shadow
    ctx.saveGState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0.0, alpha: 0.24)
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.014)
    shadow.shadowBlurRadius = size * 0.026
    shadow.set()
    NSColor(srgbRed: 0.980, green: 0.137, blue: 0.231, alpha: 1.0).setFill()
    squircle.fill()
    ctx.restoreGState()

    // AudioStage signature vibrant coral-red vertical gradient (#FC5C74 -> #FA233B)
    ctx.saveGState()
    squircle.addClip()
    let gradient = NSGradient(
        starting: NSColor(srgbRed: 0.988, green: 0.361, blue: 0.455, alpha: 1.0),
        ending: NSColor(srgbRed: 0.980, green: 0.137, blue: 0.231, alpha: 1.0)
    )!
    gradient.draw(in: rect, angle: -90)
    ctx.restoreGState()

    // 100% pure solid white centered glyph (zero semi-transparent elements so macOS Dark/Glass
    // segmentation extracts the foreground identically to AudioStage.app)
    ctx.saveGState()
    let glyphShadow = NSShadow()
    glyphShadow.shadowColor = NSColor(srgbRed: 0.55, green: 0.04, blue: 0.12, alpha: 0.20)
    glyphShadow.shadowOffset = NSSize(width: 0, height: -size * 0.008)
    glyphShadow.shadowBlurRadius = size * 0.016
    glyphShadow.set()

    let cx = rect.midX
    let cy = rect.midY
    let w = rect.width
    let h = rect.height

    NSColor.white.setStroke()
    NSColor.white.setFill()

    // 1. Compact centered headphone headband arc
    let arcRadius = w * 0.235
    let arcCenter = NSPoint(x: cx, y: cy - h * 0.015)
    let headband = NSBezierPath()
    headband.appendArc(withCenter: arcCenter, radius: arcRadius, startAngle: 14, endAngle: 166, clockwise: false)
    headband.lineWidth = w * 0.064
    headband.lineCapStyle = .round
    headband.stroke()

    // 2. Left & Right earcups
    let cupW = w * 0.115
    let cupH = h * 0.265
    let cupY = cy - h * 0.185
    let leftCup = NSRect(x: cx - arcRadius - cupW * 0.48, y: cupY, width: cupW, height: cupH)
    let rightCup = NSRect(x: cx + arcRadius - cupW * 0.52, y: cupY, width: cupW, height: cupH)
    NSBezierPath(roundedRect: leftCup, xRadius: cupW * 0.48, yRadius: cupW * 0.48).fill()
    NSBezierPath(roundedRect: rightCup, xRadius: cupW * 0.48, yRadius: cupW * 0.48).fill()

    // 3. Pure solid white 3-bar A|B alignment motif (echoing AudioStage's 3-bar EQ silhouette)
    let centerBarW = w * 0.048
    let centerBarH = h * 0.33
    let centerBar = NSRect(x: cx - centerBarW / 2, y: cy - centerBarH * 0.56, width: centerBarW, height: centerBarH)
    NSBezierPath(roundedRect: centerBar, xRadius: centerBarW / 2, yRadius: centerBarW / 2).fill()

    let sideBarW = w * 0.044
    let sideBarH = h * 0.175
    let sideOffset = w * 0.088
    let sideY = cy - sideBarH * 0.62
    let leftBar = NSRect(x: cx - sideOffset - sideBarW / 2, y: sideY, width: sideBarW, height: sideBarH)
    let rightBar = NSRect(x: cx + sideOffset - sideBarW / 2, y: sideY, width: sideBarW, height: sideBarH)
    NSBezierPath(roundedRect: leftBar, xRadius: sideBarW / 2, yRadius: sideBarW / 2).fill()
    NSBezierPath(roundedRect: rightBar, xRadius: sideBarW / 2, yRadius: sideBarW / 2).fill()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let icnsChunks: [(String, Int)] = [
    ("ic04", 16),   // 16x16
    ("ic11", 32),   // 16x16@2x
    ("ic05", 32),   // 32x32
    ("ic12", 64),   // 32x32@2x
    ("ic07", 128),  // 128x128
    ("ic13", 256),  // 128x128@2x
    ("ic08", 256),  // 256x256
    ("ic14", 512),  // 256x256@2x
    ("ic09", 512),  // 512x512
    ("ic10", 1024)  // 512x512@2x
]

func appendBigEndian(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var body = Data()
for (osType, px) in icnsChunks {
    let png = renderAppIcon(pixelSize: px)
    body.append(contentsOf: osType.utf8)
    appendBigEndian(UInt32(8 + png.count), to: &body)
    body.append(png)
}

// Append standard iconutil `info` metadata chunk so macOS IconServices dark/glass adaptation matches AudioStage.app
let infoDict: NSDictionary = [
    "name": "icon",
    "assetcatalog-reference": NSDictionary()
]
if let infoData = try? NSKeyedArchiver.archivedData(withRootObject: infoDict, requiringSecureCoding: false) {
    body.append(contentsOf: "info".utf8)
    appendBigEndian(UInt32(8 + infoData.count), to: &body)
    body.append(infoData)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
appendBigEndian(UInt32(8 + body.count), to: &icnsData)
icnsData.append(body)

try icnsData.write(to: icnsPath)
print("Generated \(icnsPath.path) (\(icnsData.count) bytes)")
