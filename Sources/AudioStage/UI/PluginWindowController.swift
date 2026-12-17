import AppKit
import AudioToolbox
import AVFAudio
import CoreAudioKit

@MainActor
private final class PluginHostWindow: NSWindow {
    var onCommandB: () -> Void = {}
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
        case "b":
            onCommandB()
            return true
        case "m":
            onCommandM()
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
    private static let frameAutosaveName = NSWindow.FrameAutosaveName("AudioStagePluginWindow")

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

    private var preferredSizeObservation: NSKeyValueObservation?
    private var frameObservers: [NSObjectProtocol] = []
    private var isSyncingSize = false

    var onWillHideOrResign: () -> Void = {}
    var onDidHide: () -> Void = {}
    var onPinStateChanged: (Bool) -> Void = { _ in }
    var onShortcutToggleBypass: () -> Void = {}
    var onShortcutToggleSignalMonitor: () -> Void = {}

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
                    setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: size)
                }
            }
            installSizeObservers(for: cachedVC, window: targetWindow)
        } else {
            cachedUnitID = unitID
            clearSizeObservers()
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
            installSizeObservers(for: cachedVC, window: targetWindow)
            return
        }
        cachedUnitID = unitID
        clearSizeObservers()
        cachedViewController = nil
        cachedContentSize = nil
        targetWindow.title = title
        attachViewController(for: audioUnit, to: targetWindow)
    }

    func hide() {
        viewRequestTask?.cancel()
        viewRequestTask = nil
        clearSizeObservers()
        cachedViewController?.view.isHidden = true
        window?.contentViewController = nil
        window?.orderOut(nil)
    }

    func invalidateLoadedUnit() {
        viewRequestTask?.cancel()
        viewRequestTask = nil
        clearSizeObservers()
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
        clearSizeObservers()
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

        // AUv2/JUCE plugins drive their own size (often with a locked aspect ratio) via their
        // internal corner resizer or UI scale menu and ignore external NSWindow border drags.
        // Keeping the host window non-resizable while tracking the plugin's view frame prevents
        // empty gray borders and matches Logic Pro's AU hosting behavior.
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
        newWindow.onCommandM = { [weak self] in
            self?.onShortcutToggleSignalMonitor()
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

    private func clearSizeObservers() {
        preferredSizeObservation?.invalidate()
        preferredSizeObservation = nil
        for token in frameObservers {
            NotificationCenter.default.removeObserver(token)
        }
        frameObservers.removeAll()
    }

    private func collectPluginViews(from root: NSView, maxDepth: Int) -> [NSView] {
        var result: [NSView] = [root]
        guard maxDepth > 0 else { return result }
        if root.subviews.count == 1, let onlyChild = root.subviews.first {
            result.append(contentsOf: collectPluginViews(from: onlyChild, maxDepth: maxDepth - 1))
        }
        return result
    }

    private func installSizeObservers(for vc: NSViewController, window targetWindow: NSWindow) {
        clearSizeObservers()

        preferredSizeObservation = vc.observe(\.preferredContentSize, options: [.new]) { [weak self, weak targetWindow, weak vc] _, change in
            guard let newSize = change.newValue else { return }
            Task { @MainActor [weak self, weak targetWindow, weak vc] in
                guard let self, let targetWindow, let vc else { return }
                self.handlePluginInitiatedResize(newSize, in: targetWindow, vc: vc)
            }
        }

        // Observe vc.view and nested single-child AUv2 bridge / JUCE wrapper views (up to depth 3)
        // so dragging the plugin's own corner handle resizes the host window 1:1 in real time.
        for observedView in collectPluginViews(from: vc.view, maxDepth: 3) {
            observedView.postsFrameChangedNotifications = true
            let token = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: observedView,
                queue: .main
            ) { [weak self, weak targetWindow, weak vc, weak observedView] _ in
                Task { @MainActor [weak self, weak targetWindow, weak vc, weak observedView] in
                    guard let self, let targetWindow, let vc, let observedView else { return }
                    self.handlePluginInitiatedResize(observedView.frame.size, in: targetWindow, vc: vc)
                }
            }
            frameObservers.append(token)
        }
    }

    private func handlePluginInitiatedResize(_ requestedSize: NSSize, in targetWindow: NSWindow, vc: NSViewController) {
        guard !isSyncingSize,
              targetWindow.contentViewController === vc,
              requestedSize.width >= 100,
              requestedSize.height >= 100 else {
            return
        }

        let currentSize = targetWindow.contentLayoutRect.size
        guard abs(requestedSize.width - currentSize.width) > 1.0 ||
              abs(requestedSize.height - currentSize.height) > 1.0 else {
            return
        }

        setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: requestedSize)
    }

    private func setWindowContentSizeKeepingTopLeft(_ targetWindow: NSWindow, contentSize: NSSize) {
        isSyncingSize = true
        defer { isSyncingSize = false }

        var clamped = contentSize
        if let visible = (targetWindow.screen ?? NSScreen.main)?.visibleFrame {
            let chrome = targetWindow.frameRect(forContentRect: NSRect(origin: .zero, size: .zero)).size
            let maxW = max(320, visible.width - chrome.width - 20)
            let maxH = max(200, visible.height - chrome.height - 20)
            clamped.width = min(max(320, clamped.width), maxW)
            clamped.height = min(max(200, clamped.height), maxH)
        }

        let oldFrame = targetWindow.frame
        let newFrameSize = targetWindow.frameRect(forContentRect: NSRect(origin: .zero, size: clamped)).size
        let newOrigin = NSPoint(
            x: oldFrame.origin.x,
            y: oldFrame.origin.y + (oldFrame.size.height - newFrameSize.height)
        )
        var newFrame = NSRect(origin: newOrigin, size: newFrameSize)

        if let visible = (targetWindow.screen ?? NSScreen.main)?.visibleFrame {
            if newFrame.maxX > visible.maxX {
                newFrame.origin.x = max(visible.minX, visible.maxX - newFrame.width)
            }
            if newFrame.minY < visible.minY {
                newFrame.origin.y = visible.minY
            }
        }

        cachedContentSize = clamped
        targetWindow.setFrame(newFrame, display: true, animate: false)
        if let vc = cachedViewController {
            vc.view.setFrameSize(clamped)
        }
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
            self.setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: targetSize)
            self.installSizeObservers(for: resolvedVC, window: targetWindow)
        }
    }
}
