import AppKit
import Foundation

@MainActor
struct SignalMonitorState: Sendable {
    var isRunning: Bool = false
    var chainSummary: String = "Standby"
    var telemetry: RenderTelemetrySnapshot = RenderTelemetrySnapshot()
}

@MainActor
private final class SignalMonitorPanel: NSPanel {
    var onCommandB: () -> Void = {}
    var onCommandE: () -> Void = {}
    var onCommandM: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }

        switch key {
        case "w":
            performClose(nil)
            return true
        case "m":
            onCommandM()
            return true
        case "b":
            onCommandB()
            return true
        case "e":
            onCommandE()
            return true
        case "q":
            NSApp.terminate(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}

/// Clean macOS-native spatial stage monitor (zero gray card background, zero border clutter):
/// - Atmos 7.1.4 mode:
///   - Outer 7 Bed speakers (`C 0°`, `L/R ±42°`, `Ls/Rs ±90°`, `Lb/Rb ±138°`) arranged in a cohesive near-circular
///     surround ring (aspect locked ~1.68:1 so widening the panel never stretches it flat) as vertical micro-bars (`.systemTeal`).
///   - Inner 4 Height speakers (`Tfl, Tfr, Trl, Trr`) at symmetric 2x2 corners as glowing breathing dots (appearance-tuned cyan + soft radial halo).
///   - Minimal 5.5 pt center listener origin dot.
///   - Right-hand independent L1 `LFE` (`120 Hz` post-LPF) vertical micro-bar (`.systemIndigo`), vertically centered at ~64% stage height.
/// - Stereo mode: hides LFE column and shows substantial `L / R` vertical micro-bars with the listener origin nudged
///   subtly behind midpoint for a natural nearfield listening triangle.
@MainActor
private final class SpatialStageMonitorView: NSView {
    private struct BedNodeSpec {
        let channelIndex: Int
        let label: String
        /// Polar azimuth in degrees (`0°` = front center, `+` = right / clockwise, `-` = left / counter-clockwise).
        let azimuthDeg: CGFloat
        /// Bit flag matching `RenderTelemetrySnapshot.stereoSpeakerMask`.
        let stereoMaskBit: UInt8
    }

    private struct HeightNodeSpec {
        let channelIndex: Int
        let label: String
        let xSign: CGFloat // -1 left, +1 right
        let ySign: CGFloat // -1 front (up), +1 rear (down)
    }

    private static let bedNodes: [BedNodeSpec] = [
        BedNodeSpec(channelIndex: 2, label: "C", azimuthDeg: 0.0, stereoMaskBit: 1 << 2),
        BedNodeSpec(channelIndex: 0, label: "L", azimuthDeg: -42.0, stereoMaskBit: 1 << 0),
        BedNodeSpec(channelIndex: 1, label: "R", azimuthDeg: 42.0, stereoMaskBit: 1 << 1),
        BedNodeSpec(channelIndex: 4, label: "Ls", azimuthDeg: -90.0, stereoMaskBit: 1 << 3),
        BedNodeSpec(channelIndex: 5, label: "Rs", azimuthDeg: 90.0, stereoMaskBit: 1 << 4),
        BedNodeSpec(channelIndex: 6, label: "Lb", azimuthDeg: -138.0, stereoMaskBit: 1 << 5),
        BedNodeSpec(channelIndex: 7, label: "Rb", azimuthDeg: 138.0, stereoMaskBit: 1 << 6)
    ]

    private static let frontArcNodes: [BedNodeSpec] = [
        BedNodeSpec(channelIndex: 2, label: "C", azimuthDeg: 0.0, stereoMaskBit: 1 << 2),
        BedNodeSpec(channelIndex: 0, label: "L", azimuthDeg: -38.0, stereoMaskBit: 1 << 0),
        BedNodeSpec(channelIndex: 1, label: "R", azimuthDeg: 38.0, stereoMaskBit: 1 << 1)
    ]

    private static let heightNodes: [HeightNodeSpec] = [
        HeightNodeSpec(channelIndex: 8, label: "Tfl", xSign: -1.0, ySign: -1.0),
        HeightNodeSpec(channelIndex: 9, label: "Tfr", xSign: 1.0, ySign: -1.0),
        HeightNodeSpec(channelIndex: 10, label: "Trl", xSign: -1.0, ySign: 1.0),
        HeightNodeSpec(channelIndex: 11, label: "Trr", xSign: 1.0, ySign: 1.0)
    ]

    private var isMultichannel: Bool = false
    private var isStereoSpatialized: Bool = false
    private var stereoSpeakerMask: UInt8 = 0b0000_0011
    private var drawnShape: (Bool, Bool, UInt8)?
    /// Smoothed normalized display levels `[0, 1]` with VU-style ballistics (85 ms attack / 280 ms release at 30 Hz).
    private var displayedNorm: [CGFloat] = Array(repeating: 0.0, count: 12)

    override var isFlipped: Bool { true }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private var troughFillColor: NSColor {
        NSColor.labelColor.withAlphaComponent(isDarkAppearance ? 0.13 : 0.085)
    }

    private var heightDotBaseColor: NSColor {
        if isDarkAppearance {
            return .systemCyan
        }
        return NSColor(calibratedRed: 0.0, green: 0.62, blue: 0.85, alpha: 1.0)
    }

    func update(
        isMultichannel: Bool,
        isStereoSpatialized: Bool,
        stereoSpeakerMask: UInt8,
        channelRMS: [Float],
        dt: CGFloat = 1.0 / 30.0
    ) {
        self.isMultichannel = isMultichannel
        self.isStereoSpatialized = isStereoSpatialized
        self.stereoSpeakerMask = stereoSpeakerMask
        let shape = (isMultichannel, isStereoSpatialized, stereoSpeakerMask), before = displayedNorm
        // Silence draws the same picture 30 times a second. Once it has settled, stop.
        defer {
            if before != displayedNorm || drawnShape.map({ $0 != shape }) ?? true { needsDisplay = true }
            drawnShape = shape
        }
        let attackAlpha = 1.0 - exp(-dt / 0.085)
        let releaseAlpha = 1.0 - exp(-dt / 0.280)

        for i in 0..<12 {
            let rms = i < channelRMS.count ? channelRMS[i] : 0.0
            let target: CGFloat
            if rms > 1e-5 {
                let db = 20.0 * log10f(rms)
                target = CGFloat(max(0.0, min(1.0, (db + 54.0) / 48.0)))
            } else {
                target = 0.0
            }
            let prev = displayedNorm[i]
            let alpha = (target >= prev) ? attackAlpha : releaseAlpha
            var next = prev + (target - prev) * alpha
            if target == 0.0 && next < 0.002 {
                next = 0.0
            }
            displayedNorm[i] = next
        }
    }

    func reset() {
        isMultichannel = false
        isStereoSpatialized = false
        stereoSpeakerMask = 0b0000_0011
        displayedNorm = Array(repeating: 0.0, count: 12)
        drawnShape = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if isMultichannel {
            drawAtmosStage(in: bounds)
        } else if isStereoSpatialized && stereoSpeakerMask != 0 {
            drawStereoVirtualStage(in: bounds)
        } else {
            drawStereoPassthroughStage(in: bounds)
        }
    }

    private func drawAtmosStage(in rect: NSRect) {
        let lfeColumnWidth = max(46.0, min(68.0, rect.width * 0.12))
        let dividerX = rect.maxX - lfeColumnWidth
        let stageRect = NSRect(
            x: rect.minX + 4.0,
            y: rect.minY + 2.0,
            width: max(140.0, dividerX - rect.minX - 10.0),
            height: max(108.0, rect.height - 4.0)
        )

        let barHeight = max(20.0, min(46.0, stageRect.height * 0.19))
        let barWidth = max(7.5, min(13.5, stageRect.width / 34.0))
        let labelFontSize = max(8.5, min(11.0, stageRect.height * 0.055))
        let labelHeight = labelFontSize + 2.5
        let nodeTotalHeight = barHeight + 2.0 + labelHeight

        // Slightly shift visual center down (+4 pt) so top margin above C equals bottom margin below Lb/Rb.
        let centerX = stageRect.midX
        let centerY = stageRect.midY + 4.0
        let ry = max(36.0, (stageRect.height - nodeTotalHeight) * 0.485)
        let rx = max(62.0, min((stageRect.width - 28.0) * 0.44, ry * 1.68))

        // Outer 7 Bed speakers along cohesive near-circular surround ring
        for node in Self.bedNodes {
            let rad = node.azimuthDeg * .pi / 180.0
            let x = centerX + rx * sin(rad)
            let y = centerY - ry * cos(rad)
            let norm = node.channelIndex < displayedNorm.count ? displayedNorm[node.channelIndex] : 0.0
            let topY = y - nodeTotalHeight * 0.5
            drawVerticalMicroBar(
                centerX: x,
                topY: topY,
                barWidth: barWidth,
                barHeight: barHeight,
                label: node.label,
                norm: norm,
                baseColor: .systemTeal,
                labelFontSize: labelFontSize
            )
        }

        // Inner 4 Height speakers at symmetric 2x2 corners as fixed-trough concentric optical orbs
        let innerDX = rx * 0.38
        let innerDY = ry * 0.45
        let dotDiameter = max(11.0, min(22.0, stageRect.height * 0.095))
        for node in Self.heightNodes {
            let x = centerX + node.xSign * innerDX
            let y = centerY + node.ySign * innerDY - 2.0
            let norm = node.channelIndex < displayedNorm.count ? displayedNorm[node.channelIndex] : 0.0
            drawGlowingHeightDot(
                center: NSPoint(x: x, y: y),
                diameter: dotDiameter,
                label: node.label,
                norm: norm
            )
        }

        // Minimal center listener origin
        drawListenerOrigin(at: NSPoint(x: centerX, y: centerY))

        // Right-hand independent L1 LFE column (post-120 Hz Butterworth LPF RMS), vertically centered at ~66% stage height
        let lfeCenterX = dividerX + lfeColumnWidth * 0.5
        let captionFontSize = max(7.5, min(9.5, stageRect.height * 0.045))
        let topCaptionAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: captionFontSize, weight: .medium),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let caption = NSString(string: "120 Hz")
        let captionSize = caption.size(withAttributes: topCaptionAttrs)

        let lfeBarHeight = max(46.0, min(220.0, stageRect.height * 0.66))
        let lfeBarWidth = max(9.0, min(14.5, lfeColumnWidth * 0.20))
        let lfeTotalHeight = captionSize.height + 4.0 + lfeBarHeight + 2.0 + labelHeight
        let lfeTopY = stageRect.midY - lfeTotalHeight * 0.5

        // Subtle 0.5 pt hairline divider aligned exactly to the LFE block's vertical span
        let dividerPath = NSBezierPath()
        dividerPath.move(to: NSPoint(x: dividerX, y: lfeTopY + 2.0))
        dividerPath.line(to: NSPoint(x: dividerX, y: lfeTopY + lfeTotalHeight - 2.0))
        NSColor.separatorColor.withAlphaComponent(0.30).setStroke()
        dividerPath.lineWidth = 0.5
        dividerPath.stroke()

        caption.draw(
            at: NSPoint(x: lfeCenterX - captionSize.width * 0.5, y: lfeTopY),
            withAttributes: topCaptionAttrs
        )

        let lfeBarTop = lfeTopY + captionSize.height + 4.0
        let lfeNorm = displayedNorm.count > 3 ? displayedNorm[3] : 0.0
        drawVerticalMicroBar(
            centerX: lfeCenterX,
            topY: lfeBarTop,
            barWidth: lfeBarWidth,
            barHeight: lfeBarHeight,
            label: "LFE",
            norm: lfeNorm,
            baseColor: .systemIndigo,
            labelFontSize: labelFontSize
        )
    }

    private func drawStereoVirtualStage(in rect: NSRect) {
        let stageRect = rect.insetBy(dx: 8.0, dy: 4.0)
        let hasSurrounds = (stereoSpeakerMask & 0b0111_1000) != 0

        if hasSurrounds {
            // Surround 4.0 / Surround 6.0: cohesive polar surround ring showing only active virtual speakers.
            let barHeight = max(21.0, min(48.0, stageRect.height * 0.21))
            let barWidth = max(8.0, min(14.5, stageRect.width / 34.0))
            let labelFontSize = max(8.5, min(11.0, stageRect.height * 0.055))
            let labelHeight = labelFontSize + 2.5
            let nodeTotalHeight = barHeight + 2.0 + labelHeight

            let centerX = stageRect.midX
            let centerY = stageRect.midY + 4.0
            let ry = max(36.0, (stageRect.height - nodeTotalHeight) * 0.48)
            let rx = max(62.0, min((stageRect.width - 32.0) * 0.44, ry * 1.68))

            for node in Self.bedNodes where (stereoSpeakerMask & node.stereoMaskBit) != 0 {
                let rad = node.azimuthDeg * .pi / 180.0
                let x = centerX + rx * sin(rad)
                let y = centerY - ry * cos(rad)
                let norm = node.channelIndex < displayedNorm.count ? displayedNorm[node.channelIndex] : 0.0
                drawVerticalMicroBar(
                    centerX: x,
                    topY: y - nodeTotalHeight * 0.5,
                    barWidth: barWidth,
                    barHeight: barHeight,
                    label: node.label,
                    norm: norm,
                    baseColor: .systemTeal,
                    labelFontSize: labelFontSize
                )
            }

            drawListenerOrigin(at: NSPoint(x: centerX, y: centerY))
        } else {
            // Nearfield (L/R or L/C/R with Center Focus): balanced front listening arc above lower-centered listener.
            let barHeight = max(28.0, min(68.0, stageRect.height * 0.34))
            let barWidth = max(10.0, min(16.5, stageRect.width * 0.032))
            let labelFontSize = max(9.0, min(11.5, stageRect.height * 0.058))
            let labelHeight = labelFontSize + 2.5
            let nodeTotalHeight = barHeight + 2.0 + labelHeight

            let centerX = stageRect.midX
            let listenerY = stageRect.minY + stageRect.height * 0.72
            let arcRY = max(36.0, (listenerY - stageRect.minY - nodeTotalHeight * 0.55) * 0.88)
            let arcRX = max(64.0, min((stageRect.width - 40.0) * 0.40, arcRY * 1.65))

            for node in Self.frontArcNodes where (stereoSpeakerMask & node.stereoMaskBit) != 0 {
                let rad = node.azimuthDeg * .pi / 180.0
                let x = centerX + arcRX * sin(rad)
                let y = listenerY - arcRY * cos(rad)
                let topY = max(stageRect.minY + 2.0, y - nodeTotalHeight * 0.5)
                let norm = node.channelIndex < displayedNorm.count ? displayedNorm[node.channelIndex] : 0.0
                drawVerticalMicroBar(
                    centerX: x,
                    topY: topY,
                    barWidth: barWidth,
                    barHeight: barHeight,
                    label: node.label,
                    norm: norm,
                    baseColor: .systemTeal,
                    labelFontSize: labelFontSize
                )
            }

            drawListenerOrigin(at: NSPoint(x: centerX, y: listenerY))
        }
    }

    private func drawStereoPassthroughStage(in rect: NSRect) {
        let stageRect = rect.insetBy(dx: 10.0, dy: 6.0)
        let labelFontSize = max(9.5, min(12.0, stageRect.height * 0.06))
        let labelHeight = labelFontSize + 2.5
        let barHeight = max(54.0, min(180.0, stageRect.height * 0.62))
        let barTop = stageRect.midY - (barHeight + labelHeight + 2.0) * 0.5 - 3.0
        let barWidth = max(13.0, min(22.0, stageRect.width * 0.038))

        let centerX = stageRect.midX
        // Nudge listener origin slightly behind bar midpoint for a subtle nearfield stereo triangle feel.
        let listenerY = barTop + barHeight * 0.5 + max(9.0, barHeight * 0.12)
        let spread = max(56.0, min(180.0, stageRect.width * 0.21))

        let normL = displayedNorm.count > 0 ? displayedNorm[0] : 0.0
        let normR = displayedNorm.count > 1 ? displayedNorm[1] : 0.0

        drawVerticalMicroBar(
            centerX: centerX - spread,
            topY: barTop,
            barWidth: barWidth,
            barHeight: barHeight,
            label: "L",
            norm: normL,
            baseColor: .systemTeal,
            labelFontSize: labelFontSize
        )
        drawVerticalMicroBar(
            centerX: centerX + spread,
            topY: barTop,
            barWidth: barWidth,
            barHeight: barHeight,
            label: "R",
            norm: normR,
            baseColor: .systemTeal,
            labelFontSize: labelFontSize
        )

        drawListenerOrigin(at: NSPoint(x: centerX, y: listenerY))
    }

    private func drawVerticalMicroBar(
        centerX: CGFloat,
        topY: CGFloat,
        barWidth: CGFloat,
        barHeight: CGFloat,
        label: String,
        norm: CGFloat,
        baseColor: NSColor,
        labelFontSize: CGFloat
    ) {
        let radius = min(barWidth * 0.44, 3.5)

        let troughRect = NSRect(x: centerX - barWidth * 0.5, y: topY, width: barWidth, height: barHeight)
        let troughPath = NSBezierPath(roundedRect: troughRect, xRadius: radius, yRadius: radius)
        troughFillColor.setFill()
        troughPath.fill()

        if norm > 0.02 {
            let fillHeight = max(min(barHeight, 2.5), barHeight * norm)
            let fillY = troughRect.maxY - fillHeight
            let fillRect = NSRect(x: troughRect.minX, y: fillY, width: barWidth, height: fillHeight)

            NSGraphicsContext.saveGraphicsState()
            troughPath.addClip()
            baseColor.withAlphaComponent(0.36 + 0.64 * norm).setFill()
            NSBezierPath(rect: fillRect).fill()

            let capHeight: CGFloat = min(2.0, fillHeight)
            let capRect = NSRect(x: troughRect.minX, y: fillY, width: barWidth, height: capHeight)
            baseColor.blended(withFraction: 0.42, of: .white)?.withAlphaComponent(0.85).setFill()
            NSBezierPath(rect: capRect).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        let labelColor: NSColor = norm > 0.05
            ? NSColor.labelColor.withAlphaComponent(0.68 + 0.26 * norm)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.62)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: labelFontSize, weight: .medium),
            .foregroundColor: labelColor
        ]
        let text = NSString(string: label)
        let textSize = text.size(withAttributes: attrs)
        text.draw(
            at: NSPoint(x: centerX - textSize.width * 0.5, y: troughRect.maxY + 2.0),
            withAttributes: attrs
        )
    }

    private func drawGlowingHeightDot(
        center: NSPoint,
        diameter: CGFloat,
        label: String,
        norm: CGFloat
    ) {
        let radius = diameter * 0.5
        let dotColor = heightDotBaseColor

        // 1. Restrained outer bloom only at higher levels (norm > 0.35)
        if norm > 0.35 {
            let bloom = (norm - 0.35) / 0.65
            let haloRadius = radius + 1.5 + 4.5 * bloom
            let haloRect = NSRect(
                x: center.x - haloRadius,
                y: center.y - haloRadius,
                width: haloRadius * 2.0,
                height: haloRadius * 2.0
            )
            let haloAlpha: CGFloat = (isDarkAppearance ? 0.28 : 0.20) * bloom
            if let gradient = NSGradient(
                starting: dotColor.withAlphaComponent(haloAlpha),
                ending: dotColor.withAlphaComponent(0.0)
            ) {
                gradient.draw(in: NSBezierPath(ovalIn: haloRect), relativeCenterPosition: .zero)
            }
        }

        // 2. Fixed neutral circular trough (100% scale reference matching outer Bed micro-bars)
        let troughRect = NSRect(x: center.x - radius, y: center.y - radius, width: diameter, height: diameter)
        let troughPath = NSBezierPath(ovalIn: troughRect)
        troughFillColor.setFill()
        troughPath.fill()

        // 3. Concentric growing optical orb with smooth 3-stop radial gradient (zero hard-edged bull's-eye)
        if norm > 0.02 {
            let fillRadius = radius * (0.24 + 0.76 * pow(norm, 0.72))
            let fillRect = NSRect(
                x: center.x - fillRadius,
                y: center.y - fillRadius,
                width: fillRadius * 2.0,
                height: fillRadius * 2.0
            )
            let coreHighlight = (dotColor.blended(withFraction: isDarkAppearance ? 0.44 : 0.32, of: .white) ?? dotColor)
                .withAlphaComponent(0.80 + 0.20 * norm)
            let midBody = dotColor.withAlphaComponent(0.74 + 0.26 * norm)
            let rimEdge = dotColor.withAlphaComponent(0.58 + 0.34 * norm)

            if let orbGradient = NSGradient(colorsAndLocations: (coreHighlight, 0.0), (midBody, 0.58), (rimEdge, 1.0)) {
                orbGradient.draw(in: NSBezierPath(ovalIn: fillRect), relativeCenterPosition: .zero)
            } else {
                midBody.setFill()
                NSBezierPath(ovalIn: fillRect).fill()
            }
        }

        let labelColor: NSColor = norm > 0.05
            ? NSColor.labelColor.withAlphaComponent(0.68 + 0.26 * norm)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.62)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8.0, weight: .medium),
            .foregroundColor: labelColor
        ]
        let text = NSString(string: label)
        let textSize = text.size(withAttributes: attrs)
        text.draw(
            at: NSPoint(x: center.x - textSize.width * 0.5, y: center.y + radius + 2.5),
            withAttributes: attrs
        )
    }

    private func drawListenerOrigin(at center: NSPoint) {
        let outerRadius: CGFloat = 3.0
        let outerRect = NSRect(
            x: center.x - outerRadius,
            y: center.y - outerRadius,
            width: outerRadius * 2.0,
            height: outerRadius * 2.0
        )
        let outerPath = NSBezierPath(ovalIn: outerRect)
        NSColor.secondaryLabelColor.withAlphaComponent(0.42).setStroke()
        outerPath.lineWidth = 1.0
        outerPath.stroke()

        let innerRadius: CGFloat = 1.1
        let innerRect = NSRect(
            x: center.x - innerRadius,
            y: center.y - innerRadius,
            width: innerRadius * 2.0,
            height: innerRadius * 2.0
        )
        NSColor.secondaryLabelColor.withAlphaComponent(0.55).setFill()
        NSBezierPath(ovalIn: innerRect).fill()
    }
}

/// Thin horizontal stereo output peak bars (`-48` to `0 dBFS` log scale) with 1.5 s peak-hold tick.
@MainActor
private final class StereoPeakMeterView: NSView {
    private var peakL: Float = 0.0
    private var peakR: Float = 0.0
    private var holdL: Float = 0.0
    private var holdR: Float = 0.0
    private var holdTimerL: Int = 0
    private var holdTimerR: Int = 0

    override var isFlipped: Bool { true }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    func update(peakL: Float, peakR: Float) {
        let before = (self.peakL, self.peakR, holdL, holdR)
        // The hold timers keep counting while the picture stays the same.
        defer { if before != (self.peakL, self.peakR, holdL, holdR) { needsDisplay = true } }
        self.peakL = peakL
        self.peakR = peakR

        if peakL >= holdL {
            holdL = peakL
            holdTimerL = 45 // 1.5 s at 30 Hz
        } else if holdTimerL > 0 {
            holdTimerL -= 1
        } else {
            holdL *= 0.92
            if holdL < 1e-4 { holdL = 0.0 }
        }

        if peakR >= holdR {
            holdR = peakR
            holdTimerR = 45
        } else if holdTimerR > 0 {
            holdTimerR -= 1
        } else {
            holdR *= 0.92
            if holdR < 1e-4 { holdR = 0.0 }
        }
    }

    /// Called on every tick while nothing runs, so an empty meter is not drawn again.
    func reset() {
        if (peakL, peakR, holdL, holdR) != (0, 0, 0, 0) { needsDisplay = true }
        peakL = 0; peakR = 0
        holdL = 0; holdR = 0
        holdTimerL = 0; holdTimerR = 0
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let labelW: CGFloat = 14.0
        let barX: CGFloat = labelW + 4.0
        let barW: CGFloat = max(20.0, bounds.width - barX)
        let barH: CGFloat = 4.5

        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        drawBar(label: "L", y: 2.0, barX: barX, barW: barW, barH: barH, peak: peakL, hold: holdL, attrs: labelAttrs)
        drawBar(label: "R", y: 12.5, barX: barX, barW: barW, barH: barH, peak: peakR, hold: holdR, attrs: labelAttrs)
    }

    private func normalizedDB(_ linear: Float) -> CGFloat {
        guard linear > 1e-5 else { return 0.0 }
        let db = 20.0 * log10f(linear)
        return CGFloat(max(0.0, min(1.0, (db + 48.0) / 48.0)))
    }

    private func drawBar(
        label: String,
        y: CGFloat,
        barX: CGFloat,
        barW: CGFloat,
        barH: CGFloat,
        peak: Float,
        hold: Float,
        attrs: [NSAttributedString.Key: Any]
    ) {
        NSString(string: label).draw(at: NSPoint(x: 0, y: y - 3.5), withAttributes: attrs)

        let trackRect = NSRect(x: barX, y: y, width: barW, height: barH)
        let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: barH / 2.0, yRadius: barH / 2.0)
        NSColor.labelColor.withAlphaComponent(isDarkAppearance ? 0.13 : 0.085).setFill()
        trackPath.fill()

        let fillNorm = normalizedDB(peak)
        if fillNorm > 0.005 {
            let fillW = max(barH, barW * fillNorm)
            let fillRect = NSRect(x: barX, y: y, width: fillW, height: barH)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: barH / 2.0, yRadius: barH / 2.0)

            let color: NSColor
            if peak >= 0.94 { // > -0.5 dBFS
                color = .systemRed
            } else if peak >= 0.50 { // > -6 dBFS
                color = .systemOrange
            } else {
                color = .systemGreen
            }
            color.setFill()
            fillPath.fill()
        }

        let holdNorm = normalizedDB(hold)
        if holdNorm > 0.01 {
            let holdX = barX + min(barW - 1.5, max(0.0, barW * holdNorm - 1.5))
            let holdRect = NSRect(x: holdX, y: y - 0.5, width: 1.5, height: barH + 1.0)
            let holdColor: NSColor = (hold >= 0.94) ? .systemRed : .labelColor.withAlphaComponent(0.65)
            holdColor.setFill()
            NSBezierPath(rect: holdRect).fill()
        }
    }
}

@MainActor
final class SignalMonitorWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = NSWindow.FrameAutosaveName("AudioStageSignalMonitorWindowV3")
    private static let defaultWidth: CGFloat = 420.0
    private static let defaultHeight: CGFloat = 244.0
    private static let minWidth: CGFloat = 348.0
    private static let minHeight: CGFloat = 216.0
    private static let maxWidth: CGFloat = 820.0
    private static let maxHeight: CGFloat = 460.0

    private var panel: SignalMonitorPanel?
    private let pin: WindowPin
    private var refreshTimer: Timer?

    /// Names and readings stay out of the way until the pointer is over the window.
    private let chainLabel = NSTextField(labelWithString: "")
    /// One fixed-width place per reading, so a changing number never moves the others.
    private let readingLabels = (0..<5).map { _ in NSTextField(labelWithString: "") }
    private lazy var readingsRow = NSStackView(views: readingLabels)
    private static let readingWidths: [CGFloat] = [53, 55, 58, 81, 83]
    private var isHovering = false
    private let stageView = SpatialStageMonitorView()
    private let meterView = StereoPeakMeterView()
    private let badge = NSButton(title: "", target: nil, action: nil)

    var stateProvider: () -> SignalMonitorState = { SignalMonitorState() }
    var onVisibilityChanged: (Bool) -> Void = { _ in }
    var onResetClipCount: () -> Void = {}
    var onShortcutToggleBypass: () -> Void = {}
    var onShortcutOpenPluginWindow: () -> Void = {}

    init(pin: WindowPin) {
        self.pin = pin
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let targetPanel = ensurePanel()
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
        onVisibilityChanged(true)
        startTimer()
        pollAndRender()
    }

    func hide() {
        stopTimer()
        stageView.reset()
        meterView.reset()
        isHovering = false // No exit event arrives for a window that goes away.
        panel?.orderOut(nil)
        onVisibilityChanged(false)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    /// Nothing to draw or measure while the window is fully covered or on another Space.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let panel, panel.isVisible else { return }
        let seen = panel.occlusionState.contains(.visible)
        guard seen != (refreshTimer != nil) else { return }
        if seen {
            onVisibilityChanged(true)
            startTimer()
        } else {
            stopTimer()
            stageView.reset()
            meterView.reset()
            onVisibilityChanged(false)
        }
    }

    // MARK: - Private

    private func startTimer() {
        stopTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAndRender() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func pollAndRender() {
        let state = stateProvider()
        let t = state.telemetry

        // Without a running chain the reason belongs on screen: empty meters are not silence.
        let showsText = isHovering || !state.isRunning
        chainLabel.isHidden = !showsText
        readingsRow.isHidden = !showsText
        if showsText {
            chainLabel.stringValue = state.chainSummary
            let readings = state.isRunning ? Self.readings(t) : []
            for (index, label) in readingLabels.enumerated() {
                label.stringValue = index < readings.count ? (index == 0 ? "" : "· ") + readings[index] : ""
            }
        }

        let showMultichannel = state.isRunning && t.isDiscreteAtmos && t.isLiveMultichannel
        let showStereoVirtual = state.isRunning && !showMultichannel && t.isStereoSpatialized
        stageView.update(
            isMultichannel: showMultichannel,
            isStereoSpatialized: showStereoVirtual,
            stereoSpeakerMask: showStereoVirtual ? t.stereoSpeakerMask : 0b0000_0011,
            channelRMS: state.isRunning ? t.channelRMS : Array(repeating: 0.0, count: 12)
        )

        if state.isRunning {
            meterView.update(peakL: t.outPeakL, peakR: t.outPeakR)
        } else {
            meterView.reset()
        }

        if t.clipCount > 0 {
            showBadge("Clip · \(t.clipCount)", .systemOrange, "Click to clear")
        } else if state.isRunning && t.dspLoadPercent >= 80 {
            showBadge("High Load", .systemRed, "Processing is close to its time limit")
        } else if state.isRunning && (!t.isBypassed || t.isDiscreteAtmos) && t.limiterGRdB <= -0.1 {
            showBadge("Limiting", .systemYellow, String(format: "Peaks reduced by %.1f dB", -t.limiterGRdB))
        } else {
            badge.isHidden = true
        }
        badge.isEnabled = t.clipCount > 0
    }

    private func showBadge(_ title: String, _ color: NSColor, _ help: String) {
        badge.isHidden = false
        badge.title = title
        badge.toolTip = help
        badge.contentTintColor = color
        badge.layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
    }

    static func readings(_ t: RenderTelemetrySnapshot) -> [String] {
        let kHz = t.sampleRate / 1000
        let rate = abs(kHz.rounded() - kHz) < 0.05 ? "\(Int(kHz.rounded())) kHz" : String(format: "%.1f kHz", kHz)
        let processed = t.schedulingDelayFrames + t.limiterLookaheadFrames
        let frames = t.bufferFrames + (t.isBypassed && !t.isDiscreteAtmos ? 0 : processed)
        let delay = Double(frames) / max(8_000, t.sampleRate) * 1000
        let peak = max(t.outPeakL, t.outPeakR)
        var parts = [rate, String(format: "%.1f ms", delay),
                     String(format: "Load %.0f%%", max(0, min(99.9, t.dspLoadPercent))),
                     peak > 1e-5 ? String(format: "Peak %.1f dB", 20 * log10f(peak)) : "Peak -∞"]
        if let delta = t.gainDeltaDB {
            let rounded = (delta * 10).rounded() / 10
            parts.append(abs(rounded) < 0.05 ? "Delta 0.0 dB" : String(format: "Delta %+.1f dB", rounded))
        }
        return parts
    }

    private func ensurePanel() -> SignalMonitorPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = SignalMonitorPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.defaultWidth, height: Self.defaultHeight),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "Signal Monitor"
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self
        newPanel.collectionBehavior = [.moveToActiveSpace]
        newPanel.contentMinSize = NSSize(width: Self.minWidth, height: Self.minHeight)
        newPanel.contentMaxSize = NSSize(width: Self.maxWidth, height: Self.maxHeight)
        newPanel.onCommandB = { [weak self] in
            self?.onShortcutToggleBypass()
        }
        newPanel.onCommandE = { [weak self] in
            self?.onShortcutOpenPluginWindow()
        }
        newPanel.onCommandM = { [weak self] in
            self?.hide()
        }

        let content = buildContentView()
        newPanel.contentView = content

        if !newPanel.setFrameUsingName(Self.frameAutosaveName) {
            newPanel.setContentSize(NSSize(width: Self.defaultWidth, height: Self.defaultHeight))
            newPanel.center()
        } else {
            let currentContent = newPanel.contentRect(forFrameRect: newPanel.frame).size
            let clamped = NSSize(
                width: max(Self.minWidth, min(Self.maxWidth, currentContent.width)),
                height: max(Self.minHeight, min(Self.maxHeight, currentContent.height))
            )
            if abs(clamped.width - currentContent.width) > 0.5 || abs(clamped.height - currentContent.height) > 0.5 {
                newPanel.setContentSize(clamped)
            }
        }
        newPanel.setFrameAutosaveName(Self.frameAutosaveName)

        pin.install(on: newPanel)
        panel = newPanel
        return newPanel
    }

    private final class HoverView: NSView {
        var onHover: (Bool) -> Void = { _ in }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { onHover(true) }
        override func mouseExited(with event: NSEvent) { onHover(false) }
    }

    private func buildContentView() -> NSView {
        let root = HoverView(frame: NSRect(x: 0, y: 0, width: Self.defaultWidth, height: Self.defaultHeight))
        root.onHover = { [weak self] in self?.isHovering = $0 }

        for label in [chainLabel] + readingLabels {
            label.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        for (label, width) in zip(readingLabels, Self.readingWidths) {
            label.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        readingsRow.spacing = 0
        badge.target = self
        badge.action = #selector(handleResetClipCount)
        badge.isBordered = false
        badge.isHidden = true
        badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4

        for view in [stageView, meterView, chainLabel, readingsRow, badge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        readingsRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12).isActive = true
        for view in [stageView, meterView, chainLabel] {
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12).isActive = true
        }
        NSLayoutConstraint.activate([
            stageView.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            stageView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            badge.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            badge.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            badge.heightAnchor.constraint(equalToConstant: 16),
            meterView.topAnchor.constraint(equalTo: stageView.bottomAnchor, constant: 8),
            meterView.heightAnchor.constraint(equalToConstant: 20),
            chainLabel.topAnchor.constraint(equalTo: meterView.bottomAnchor, constant: 6),
            chainLabel.heightAnchor.constraint(equalToConstant: 14),
            readingsRow.topAnchor.constraint(equalTo: chainLabel.bottomAnchor, constant: 1),
            readingsRow.heightAnchor.constraint(equalToConstant: 14),
            readingsRow.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)
        ])
        return root
    }

    @objc private func handleResetClipCount() {
        onResetClipCount()
        pollAndRender()
    }
}
