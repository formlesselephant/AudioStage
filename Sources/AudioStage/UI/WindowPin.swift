import AppKit

/// The same Keep on Top control for every window that offers it. Each window keeps its own state.
@MainActor
final class WindowPin: NSObject {
    private(set) var isOn: Bool
    private weak var window: NSWindow?
    private let button = NSButton(frame: NSRect(x: 2, y: 1, width: 24, height: 22))
    var onChange: (Bool) -> Void = { _ in }

    init(isOn: Bool) {
        self.isOn = isOn
        super.init()
    }

    func install(on window: NSWindow) {
        self.window = window
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(toggle)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 32, height: 24))
        // Stays centred beside the title, whatever height the title bar gives the container.
        button.autoresizingMask = [.minYMargin, .maxYMargin]
        container.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = container
        window.addTitlebarAccessoryViewController(accessory)
        apply()
    }

    @objc private func toggle() {
        isOn.toggle()
        apply()
        onChange(isOn)
    }

    private func apply() {
        window?.level = isOn ? .floating : .normal
        let image = NSImage(systemSymbolName: isOn ? "pin.fill" : "pin", accessibilityDescription: "Keep on Top")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = isOn ? .controlAccentColor : .secondaryLabelColor
        button.toolTip = isOn ? "Keep on Top · On" : "Keep on Top · Off"
    }
}
