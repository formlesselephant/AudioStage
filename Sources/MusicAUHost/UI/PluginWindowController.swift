import AppKit
import AudioToolbox
import AVFAudio
import CoreAudioKit

@MainActor
private final class PluginHostWindow: NSWindow {
    var onCommandB: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }

        switch key {
        case "w":
            performClose(nil)
            return true
        case "b":
            onCommandB()
            return true
        case "q":
            NSApp.terminate(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}

@MainActor
final class PluginWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = NSWindow.FrameAutosaveName("MusicAUHostPluginWindow")

    private var window: PluginHostWindow?
    private var pinButton: NSButton?
    private var isPinned: Bool
    private var viewRequestTask: Task<Void, Never>?

    /// Cache the requested NSViewController per live AUAudioUnit instance.
    /// JUCE AUv2 bridges return `nil` on a second `requestViewController()` call for the same AU,
    /// so we keep the VC cached for the lifetime of that AU instance while detaching it from the
    /// NSWindow (`contentViewController = nil`) on close to stop JUCE's 60fps CVDisplayLink repainting.
    private var cachedViewController: NSViewController?
    private var cachedUnitID: ObjectIdentifier?
    private var cachedContentSize: NSSize?

    var onWillHideOrResign: () -> Void = {}
    var onDidHide: () -> Void = {}
    var onPinStateChanged: (Bool) -> Void = { _ in }
    var onShortcutToggleBypass: () -> Void = {}

    init(initialPinned: Bool = true) {
        self.isPinned = initialPinned
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    func show(for audioUnit: AUAudioUnit, title: String) {
        let unitID = ObjectIdentifier(audioUnit)
        let targetWindow = ensureWindow(title: title)
        targetWindow.title = title

        if cachedUnitID == unitID, let cachedVC = cachedViewController {
            cachedVC.view.isHidden = false
            if targetWindow.contentViewController !== cachedVC {
                targetWindow.contentViewController = cachedVC
                if let size = cachedContentSize {
                    targetWindow.setContentSize(size)
                }
            }
        } else {
            cachedUnitID = unitID
            cachedViewController = nil
            cachedContentSize = nil
            attachViewController(for: audioUnit, to: targetWindow)
        }

        NSApp.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    func refreshIfVisible(for audioUnit: AUAudioUnit, title: String) {
        let unitID = ObjectIdentifier(audioUnit)
        guard let targetWindow = window, targetWindow.isVisible else {
            if cachedUnitID != unitID {
                invalidateLoadedUnit()
            }
            return
        }
        if cachedUnitID == unitID, let cachedVC = cachedViewController {
            targetWindow.title = title
            cachedVC.view.isHidden = false
            if targetWindow.contentViewController !== cachedVC {
                targetWindow.contentViewController = cachedVC
            }
            return
        }
        cachedUnitID = unitID
        cachedViewController = nil
        cachedContentSize = nil
        targetWindow.title = title
        attachViewController(for: audioUnit, to: targetWindow)
    }

    func hide() {
        viewRequestTask?.cancel()
        viewRequestTask = nil
        cachedViewController?.view.isHidden = true
        window?.contentViewController = nil
        window?.orderOut(nil)
    }

    func invalidateLoadedUnit() {
        viewRequestTask?.cancel()
        viewRequestTask = nil
        cachedViewController?.view.isHidden = true
        cachedViewController = nil
        cachedUnitID = nil
        cachedContentSize = nil
        window?.contentViewController = nil
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onWillHideOrResign()
        viewRequestTask?.cancel()
        viewRequestTask = nil
        // Detach from the window (keeping cachedViewController for instant reopen) so JUCE stops
        // its 60fps CVDisplayLink repainting when the window is closed.
        cachedViewController?.view.isHidden = true
        sender.contentViewController = nil
        sender.orderOut(nil)
        onDidHide()
        return false
    }

    func windowDidResignKey(_ notification: Notification) {
        onWillHideOrResign()
    }

    // MARK: - Private

    private func ensureWindow(title: String) -> PluginHostWindow {
        if let existing = window {
            return existing
        }

        let newWindow = PluginHostWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = title
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.level = isPinned ? .floating : .normal
        newWindow.collectionBehavior = [.moveToActiveSpace]
        newWindow.onCommandB = { [weak self] in
            self?.onShortcutToggleBypass()
        }

        if !newWindow.setFrameUsingName(Self.frameAutosaveName) {
            newWindow.center()
        }
        newWindow.setFrameAutosaveName(Self.frameAutosaveName)

        installPinAccessory(on: newWindow)

        window = newWindow
        return newWindow
    }

    private func installPinAccessory(on targetWindow: NSWindow) {
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 32, height: 24))
        let button = NSButton(frame: NSRect(x: 2, y: 1, width: 24, height: 22))
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePin)
        container.addSubview(button)

        accessory.view = container
        targetWindow.addTitlebarAccessoryViewController(accessory)

        pinButton = button
        updatePinButtonAppearance()
    }

    @objc private func togglePin() {
        isPinned.toggle()
        window?.level = isPinned ? .floating : .normal
        updatePinButtonAppearance()
        onPinStateChanged(isPinned)
    }

    private func updatePinButtonAppearance() {
        guard let button = pinButton else { return }
        let symbolName = isPinned ? "pin.fill" : "pin"
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Pin Window")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = isPinned ? .controlAccentColor : .secondaryLabelColor
        button.toolTip = isPinned ? "Always on Top: On" : "Always on Top: Off"
    }

    private func attachViewController(for audioUnit: AUAudioUnit, to targetWindow: NSWindow) {
        viewRequestTask?.cancel()
        let expectedID = ObjectIdentifier(audioUnit)
        viewRequestTask = Task { @MainActor [weak self, weak targetWindow] in
            let customVC = await audioUnit.requestViewController()
            guard let self, let targetWindow, !Task.isCancelled, self.cachedUnitID == expectedID else {
                return
            }

            let resolvedVC: NSViewController
            if let customVC {
                resolvedVC = customVC
            } else {
                let genericVC = AUGenericViewController()
                genericVC.auAudioUnit = audioUnit
                resolvedVC = genericVC
            }

            resolvedVC.view.isHidden = false
            self.cachedViewController = resolvedVC
            targetWindow.contentViewController = resolvedVC

            var targetSize = resolvedVC.preferredContentSize
            if targetSize.width < 100 || targetSize.height < 100 {
                let fitting = resolvedVC.view.fittingSize
                if fitting.width >= 100 && fitting.height >= 100 {
                    targetSize = fitting
                } else if resolvedVC.view.frame.width >= 100 && resolvedVC.view.frame.height >= 100 {
                    targetSize = resolvedVC.view.frame.size
                } else {
                    targetSize = NSSize(width: 640, height: 420)
                }
            }
            self.cachedContentSize = targetSize
            targetWindow.setContentSize(targetSize)
        }
    }
}
