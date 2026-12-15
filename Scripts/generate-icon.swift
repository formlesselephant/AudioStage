import AppKit
import CoreGraphics

// Generates Resources/AppIcon.icns matching Apple Music's signature coral-red gradient
// with a pure solid white 3-bar EQ silhouette so macOS 27 seamlessly adapts it across
// Default Color, Dark, and Clear/Tinted (Light & Dark) icon appearances.

let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let projectDir = scriptDir.deletingLastPathComponent()
let resourcesDir = projectDir.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("MusicAUHost-\(UUID().uuidString).iconset", isDirectory: true)
let icnsPath = resourcesDir.appendingPathComponent("AppIcon.icns")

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

    // Standard macOS HIG icon canvas padding (824/1024 squircle)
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

    // Apple Music signature vibrant coral-red vertical gradient (#FC5C74 -> #FA233B)
    ctx.saveGState()
    squircle.addClip()
    let gradient = NSGradient(
        starting: NSColor(srgbRed: 0.988, green: 0.361, blue: 0.455, alpha: 1.0),
        ending: NSColor(srgbRed: 0.980, green: 0.137, blue: 0.231, alpha: 1.0)
    )!
    gradient.draw(in: rect, angle: -90)
    ctx.restoreGState()

    // Pure solid white 3-bar EQ glyph (high contrast ensures crisp macOS 27 Dark & Clear Glass extraction)
    let barW = rect.width * 0.118
    let gap = rect.width * 0.095
    let totalW = barW * 3 + gap * 2
    let startX = rect.midX - totalW / 2
    let heightRatios: [CGFloat] = [0.36, 0.58, 0.44]

    ctx.saveGState()
    let glyphShadow = NSShadow()
    glyphShadow.shadowColor = NSColor(srgbRed: 0.55, green: 0.04, blue: 0.12, alpha: 0.20)
    glyphShadow.shadowOffset = NSSize(width: 0, height: -size * 0.008)
    glyphShadow.shadowBlurRadius = size * 0.016
    glyphShadow.set()

    NSColor.white.setFill()
    for i in 0..<3 {
        let barH = rect.height * heightRatios[i]
        let x = startX + CGFloat(i) * (barW + gap)
        let y = rect.midY - barH / 2
        let barRect = NSRect(x: x, y: y, width: barW, height: barH)
        NSBezierPath(roundedRect: barRect, xRadius: barW / 2, yRadius: barW / 2).fill()
    }
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let data = renderAppIcon(pixelSize: px)
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsPath.path]
try proc.run()
proc.waitUntilExit()

if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated \(icnsPath.path)")
