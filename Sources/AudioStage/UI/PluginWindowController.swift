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
    private let pin: WindowPin
    private var viewRequestTask: Task<Void, Never>?

    /// Cache the requested NSViewController per live AUAudioUnit instance.
    /// JUCE AUv2 bridges return `nil` on a second `requestViewController()` call for the same AU,
    /// so we keep the VC cached for the lifetime of that AU instance while detaching it from the
    /// NSWindow (`contentViewController = nil`) on close to stop JUCE's 60fps CVDisplayLink repainting.
    private var cachedViewController: NSViewController?
    private var cachedUnitID: ObjectIdentifier?
    /// The plugin's own size. The window may be smaller while it is stopped at a screen edge.
    private var cachedContentSize: NSSize?
    private var refitTask: Task<Void, Never>?

    private var preferredSizeObservation: NSKeyValueObservation?
    private var frameObservers: [NSObjectProtocol] = []
    private var isSyncingSize = false

    var onWillHideOrResign: () -> Void = {}
    var onDidHide: () -> Void = {}
    var onShortcutToggleBypass: () -> Void = {}
    var onShortcutToggleSignalMonitor: () -> Void = {}
    private var isAtDefaultPosition = false

    init(pin: WindowPin) {
        self.pin = pin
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

    /// A window stopped at a screen edge shows the rest once it has been moved somewhere roomier.
    func windowDidMove(_ notification: Notification) {
        guard !isSyncingSize, refitTask == nil else { return }
        refitTask = Task { @MainActor [weak self] in
            // Not during the title bar drag, which would disturb the system's snapping.
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self else { return }
            self.refitTask = nil
            if let window = self.window, window.contentViewController != nil, let size = self.cachedContentSize,
               window.contentLayoutRect.size != size {
                self.setWindowContentSizeKeepingTopLeft(window, contentSize: size, dragging: true)
            }
        }
    }

    // MARK: - Private

    private func ensureWindow(title: String) -> PluginHostWindow {
        if let existing = window {
            return existing
        }

        // AUv2/JUCE plugins drive their own size (often with a locked aspect ratio) via their
        // internal corner resizer or UI scale menu and ignore external NSWindow border drags.
        // The size is locked to the plugin's own, which prevents empty gray borders. The window is
        // still marked resizable like Signal Monitor, whose drags do pause at other windows' edges.
        let newWindow = PluginHostWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = title
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.collectionBehavior = [.moveToActiveSpace]
        newWindow.onCommandB = { [weak self] in
            self?.onShortcutToggleBypass()
        }
        newWindow.onCommandM = { [weak self] in
            self?.onShortcutToggleSignalMonitor()
        }

        if !newWindow.setFrameUsingName(Self.frameAutosaveName) {
            newWindow.center()
            isAtDefaultPosition = true
        }
        newWindow.setFrameAutosaveName(Self.frameAutosaveName)
        newWindow.standardWindowButton(.zoomButton)?.isEnabled = false
        newWindow.contentMinSize = newWindow.contentLayoutRect.size
        newWindow.contentMaxSize = newWindow.contentLayoutRect.size

        pin.install(on: newWindow)

        window = newWindow
        return newWindow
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
            let dragging = Self.isDragging()
            Task { @MainActor [weak self, weak targetWindow, weak vc] in
                guard let self, let targetWindow, let vc else { return }
                self.handlePluginInitiatedResize(newSize, in: targetWindow, vc: vc, dragging: dragging)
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
                // Read now: our own resizing is not the plugin's, and the button may be up later.
                guard MainActor.assumeIsolated({ self?.isSyncingSize == false }) else { return }
                let dragging = MainActor.assumeIsolated { Self.isDragging() }
                Task { @MainActor [weak self, weak targetWindow, weak vc, weak observedView] in
                    guard let self, let targetWindow, let vc, let observedView else { return }
                    self.handlePluginInitiatedResize(observedView.frame.size, in: targetWindow, vc: vc, dragging: dragging)
                }
            }
            frameObservers.append(token)
        }
    }

    nonisolated private static func isDragging() -> Bool {
        NSEvent.pressedMouseButtons & 1 != 0
    }

    private func handlePluginInitiatedResize(_ requestedSize: NSSize, in targetWindow: NSWindow, vc: NSViewController,
                                             dragging: Bool) {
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

        setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: requestedSize, dragging: dragging)
    }

    /// While the plugin's corner is dragged the window stops at the screen edges with its top left
    /// corner fixed. Otherwise (opening, the plugin's scale menu) it moves so that all of it shows.
    nonisolated static func windowFrame(content: NSSize, chrome: NSSize, current: NSRect, visible: NSRect,
                                        dragging: Bool) -> NSRect {
        // A window already reaching past an edge keeps its size rather than jumping smaller.
        let roomW = dragging ? max(current.width, visible.maxX - current.minX) : visible.width - 20
        let roomH = dragging ? max(current.height, current.maxY - visible.minY) : visible.height - 20
        let width = min(max(320, content.width), max(320, roomW - chrome.width)) + chrome.width
        let height = min(max(200, content.height), max(200, roomH - chrome.height)) + chrome.height
        var frame = NSRect(x: current.minX, y: current.maxY - height, width: width, height: height)
        if !dragging {
            if frame.maxX > visible.maxX { frame.origin.x = max(visible.minX, visible.maxX - width) }
            if frame.minY < visible.minY { frame.origin.y = visible.minY }
        }
        return frame
    }

    private func setWindowContentSizeKeepingTopLeft(_ targetWindow: NSWindow, contentSize: NSSize, dragging: Bool = false) {
        isSyncingSize = true
        defer { isSyncingSize = false }

        let chrome = targetWindow.frameRect(forContentRect: .zero).size
        var newFrame = NSRect(origin: targetWindow.frame.origin,
                              size: NSSize(width: contentSize.width + chrome.width, height: contentSize.height + chrome.height))
        newFrame.origin.y = targetWindow.frame.maxY - newFrame.height
        if let visible = (targetWindow.screen ?? NSScreen.main)?.visibleFrame {
            newFrame = Self.windowFrame(content: contentSize, chrome: chrome, current: targetWindow.frame,
                                        visible: visible, dragging: dragging)
        }
        let shown = targetWindow.contentRect(forFrameRect: newFrame).size

        cachedContentSize = contentSize
        targetWindow.contentMinSize = shown
        targetWindow.contentMaxSize = shown
        targetWindow.setFrame(newFrame, display: true, animate: false)
        // The plugin keeps its size and hangs from the top, so a stopped window cuts off the bottom.
        cachedViewController?.view.frame = NSRect(x: 0, y: shown.height - contentSize.height,
                                                  width: contentSize.width, height: contentSize.height)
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
            // The plugin's real size is only known now.
            if self.isAtDefaultPosition {
                self.isAtDefaultPosition = false
                targetWindow.moveClearOfControlPanel()
            }
            self.installSizeObservers(for: resolvedVC, window: targetWindow)
        }
    }
}
