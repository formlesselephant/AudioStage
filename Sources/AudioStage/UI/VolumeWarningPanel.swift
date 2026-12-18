import AppKit

/// The render gate owns muting. Closing or discarding a panel never authorizes output.
@MainActor
final class VolumeWarningPanel: NSPanel {
    private var decision: (@MainActor (Bool) -> Void)?
    // Borderless windows must opt in to keyboard navigation, not forced activation.
    override var canBecomeKey: Bool { true }

    init(deviceName: String, decision: @escaping @MainActor (Bool) -> Void) {
        self.decision = decision
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "AudioStage"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        animationBehavior = .alertPanel

        // Use AppKit's critical image and application badge, not a modal presentation
        // or the alert's private view hierarchy.
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.layout()
        let icon = NSImageView()
        icon.image = alert.icon
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let heading = NSTextField(wrappingLabelWithString: "Output muted: volume not verified")
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let message = NSTextField(wrappingLabelWithString: "\(deviceName) may play at full volume. Remove headphones and turn down the hardware volume before continuing. Allowing output skips verification for this connection only.")
        for label in [heading, message] {
            label.preferredMaxLayoutWidth = 216
            label.widthAnchor.constraint(equalToConstant: 216).isActive = true
        }
        let details = NSStackView(views: [icon, heading, message])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 8
        details.setCustomSpacing(12, after: icon)

        let keep = NSButton(title: "Keep Muted", target: self, action: #selector(keepMuted))
        keep.keyEquivalent = "\r"
        let allow = NSButton(title: "Allow Output Once", target: self, action: #selector(allowOnce))
        let buttons = NSStackView(views: [keep, allow])
        buttons.orientation = .vertical
        buttons.spacing = 6
        for button in [keep, allow] {
            button.controlSize = .large
            button.widthAnchor.constraint(equalToConstant: 228).isActive = true
        }

        let content = NSStackView(views: [details, buttons])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 16
        content.edgeInsets = NSEdgeInsets(top: 22, left: 16, bottom: 16, right: 16)
        content.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: content.fittingSize))
        glass.style = .regular
        glass.cornerRadius = 26
        glass.contentView = content
        setContentSize(glass.frame.size)
        contentView = glass
        initialFirstResponder = keep
        defaultButtonCell = keep.cell as? NSButtonCell
    }

    func present() {
        if !isVisible { center() }
        orderFrontRegardless()
    }

    override func cancelOperation(_ sender: Any?) { close() }
    @objc private func keepMuted() { close() }
    @objc private func allowOnce() { finish(allow: true) }
    override func close() { finish(allow: false) }

    private func finish(allow: Bool) {
        guard let callback = decision else { return }
        decision = nil
        super.close()
        callback(allow)
    }
}
