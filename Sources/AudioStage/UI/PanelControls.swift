import AppKit

/// The control panel's own look for system controls. They keep their tracking, keyboard and
/// accessibility behaviour; only the drawing is replaced, in the colours of the sound field.

/// The soft ground under whatever the pointer or a press is on.
@MainActor
private func drawGround(in rect: NSRect, hovering: Bool, pressed: Bool, resting: Bool = false) {
    let alpha: CGFloat = pressed ? 1 : hovering ? 0.65 : resting ? 0.45 : 0
    guard alpha > 0 else { return }
    SoundFieldPalette.trough.withAlphaComponent(alpha).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
}

/// One line of text in the middle of `rect`, shortened at the end when it has to be.
@MainActor
private func drawText(_ text: String, in rect: NSRect, color: NSColor, weight: NSFont.Weight = .regular,
                      alignment: NSTextAlignment) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = .byTruncatingTail
    let font = NSFont.systemFont(ofSize: 13, weight: weight)
    let height = ceil(font.ascender - font.descender)
    (text as NSString).draw(in: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height),
                            withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
}

@MainActor
private func drawChevron(at center: NSPoint, color: NSColor) {
    let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        .applying(.init(paletteColors: [color]))
    guard let image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else { return }
    image.draw(in: NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
                          width: image.size.width, height: image.size.height),
               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

/// A name on the left and the current value on the right.
@MainActor
private func drawRow(name: String, value: String, in rect: NSRect, valueEnd: CGFloat, enabled: Bool) {
    let font = NSFont.systemFont(ofSize: 13)
    let nameWidth = ceil((name as NSString).size(withAttributes: [.font: font]).width) + 4
    drawText(name, in: NSRect(x: 8, y: rect.minY, width: nameWidth, height: rect.height),
             color: SoundFieldPalette.text.withAlphaComponent(enabled ? 1 : 0.45), alignment: .left)
    let start = 8 + nameWidth + 12
    drawText(value, in: NSRect(x: start, y: rect.minY, width: max(0, valueEnd - start), height: rect.height),
             color: SoundFieldPalette.title.withAlphaComponent(enabled ? 1 : 0.45), alignment: .right)
}

@MainActor
protocol PanelHovering: NSView {
    var isHovering: Bool { get set }
}

/// Text button, the left part of a row, or a lone chevron.
@MainActor
final class PanelButton: NSButton, PanelHovering {
    enum Style {
        case text(NSTextAlignment)
        /// The button's title is the value; this is the name before it.
        case row(name: String)
        case chevron
    }

    private let style: Style
    var isHovering = false { didSet { needsDisplay = true } }
    var color = SoundFieldPalette.text { didSet { needsDisplay = true } }
    /// Shows a ground even without the pointer, for the buttons that ask for attention.
    var isFilled = false
    private var height: CGFloat = 28

    init(_ title: String = "", style: Style = .text(.center), height: CGFloat = 28) {
        self.style = style
        self.height = height
        super.init(frame: .zero)
        self.title = title
        isBordered = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    override var isEnabled: Bool { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize {
        let width = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width
        return NSSize(width: ceil(width) + 16, height: height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }

    override func draw(_ dirtyRect: NSRect) {
        drawGround(in: bounds, hovering: isHovering && isEnabled, pressed: isHighlighted, resting: isFilled)
        let ink = color.withAlphaComponent(isEnabled ? 1 : 0.45)
        switch style {
        case .text(let alignment):
            drawText(title, in: bounds.insetBy(dx: 8, dy: 0), color: ink, weight: .medium, alignment: alignment)
        case .row(let name):
            drawRow(name: name, value: title, in: bounds, valueEnd: bounds.maxX - 2, enabled: isEnabled)
        case .chevron:
            drawChevron(at: NSPoint(x: bounds.midX - 1, y: bounds.midY), color: ink)
        }
    }
}

/// A pull-down that fills its row. Its first item is the value, as with any pull-down.
@MainActor
final class PanelPopUp: NSPopUpButton, PanelHovering {
    private let name: String
    var isHovering = false { didSet { needsDisplay = true } }

    init(name: String) {
        self.name = name
        super.init(frame: .zero, pullsDown: true)
        isBordered = false
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 32) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }

    override func draw(_ dirtyRect: NSRect) {
        drawGround(in: bounds, hovering: isHovering && isEnabled, pressed: isHighlighted)
        drawRow(name: name, value: itemArray.first?.title ?? "", in: bounds, valueEnd: bounds.maxX - 24, enabled: isEnabled)
        drawChevron(at: NSPoint(x: bounds.maxX - 12, y: bounds.midY),
                    color: SoundFieldPalette.text.withAlphaComponent(isEnabled ? 1 : 0.45))
    }
}

/// The system switch takes only the system's accent colour, so this one is drawn here.
@MainActor
final class PanelSwitch: NSButton {
    init() {
        super.init(frame: .zero)
        setButtonType(.toggle)
        isBordered = false
        title = ""
        setAccessibilitySubrole(.switch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 36, height: 20) }
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill() }

    override func draw(_ dirtyRect: NSRect) {
        let alpha: CGFloat = isEnabled ? 1 : 0.45
        (state == .on ? SoundFieldPalette.accent : SoundFieldPalette.trough).withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        NSColor.white.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: state == .on ? bounds.maxX - 18 : 2, y: bounds.midY - 8, width: 16, height: 16)).fill()
    }
}

/// A thin rounded bar filled from 0 dB towards a round knob.
final class GainSliderCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        guard let bounds = controlView?.bounds else { return }
        let knob = knobRect(flipped: flipped)
        let bar = NSRect(x: bounds.minX, y: rect.midY - 2.5, width: bounds.width, height: 5)
        SoundFieldPalette.trough.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
        // Where the knob's centre would be at 0 dB.
        let share = CGFloat((0 - minValue) / (maxValue - minValue))
        let zero = bounds.minX + knob.width / 2 + share * (bounds.width - knob.width)
        let filled = NSRect(x: min(zero, knob.midX), y: bar.minY, width: abs(knob.midX - zero), height: bar.height)
        SoundFieldPalette.accent.withAlphaComponent(isEnabled ? 1 : 0.45).setFill()
        filled.fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        let circle = NSBezierPath(ovalIn: NSRect(x: knobRect.midX - 7, y: knobRect.midY - 7, width: 14, height: 14))
        SoundFieldPalette.background.setFill()
        circle.fill()
        SoundFieldPalette.accent.withAlphaComponent(isEnabled ? 1 : 0.45).setStroke()
        circle.lineWidth = 2.5
        circle.stroke()
    }
}

/// The panel's solid ground. Its rounded shape also shapes the window's shadow.
final class PanelGroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        SoundFieldPalette.background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).fill()
    }
}

final class PanelLineView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }
    override func draw(_ dirtyRect: NSRect) {
        SoundFieldPalette.trough.setFill()
        bounds.fill()
    }
}
