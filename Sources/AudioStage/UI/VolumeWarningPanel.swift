import AppKit

/// The render gate owns muting. Closing or discarding a panel never authorizes output.
@MainActor
final class VolumeWarningPanel: NSPanel {
    private var decision: (@MainActor (Bool) -> Void)?

    init(deviceName: String, decision: @escaping @MainActor (Bool) -> Void) {
        self.decision = decision
        super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 210),
                   styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "AudioStage"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let heading = NSTextField(labelWithString: "Output muted: volume not verified")
        heading.font = .boldSystemFont(ofSize: 15)
        let message = NSTextField(wrappingLabelWithString: "\(deviceName) may play at full volume. Remove headphones and turn down the hardware volume before continuing. Allowing output skips verification for this connection only.")
        message.preferredMaxLayoutWidth = 392
        let keep = NSButton(title: "Keep Muted", target: self, action: #selector(keepMuted))
        keep.keyEquivalent = "\r"
        let allow = NSButton(title: "Allow Output Once", target: self, action: #selector(allowOnce))
        let buttons = NSStackView(views: [allow, keep])
        buttons.spacing = 12
        let content = NSStackView(views: [heading, message, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        contentView = content
        message.widthAnchor.constraint(equalToConstant: 392).isActive = true
        setContentSize(content.fittingSize)
        initialFirstResponder = keep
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
