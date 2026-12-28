import AppKit
import AudioToolbox
import AVFAudio
import CoreAudioKit

/// The factory named by kAudioUnitProperty_CocoaUI. AUCocoaUIBase is not importable.
@objc private protocol CocoaViewFactory {
    @objc(uiViewForAudioUnit:withSize:) func view(for unit: AudioUnit, size: NSSize) -> NSView?
}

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

    /// Set for a unit whose colours follow the system.
    var themedNode: (AUAudioUnit) -> AVAudioUnit? = { _ in nil }
    var theme = EqualizerTheme()
    private weak var themedUnit: AUAudioUnit?
    /// The appearance the cached view was built for. Nil for every other plugin.
    private var themedDark: Bool?
    /// An editor on its way out may still write the settings file.
    private weak var retiringView: NSView?
    private var appearanceObservation: NSKeyValueObservation?
    private static var nodeKey: UInt8 = 0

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
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.appearanceChanged() }
        }
    }

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    func show(for audioUnit: AUAudioUnit, title: String) {
        let unitID = ObjectIdentifier(audioUnit)
        let targetWindow = ensureWindow(title: title)
        targetWindow.title = title

        if cachedUnitID == unitID, let cachedVC = cachedViewController, themedDark == nil || themedDark == isSystemDark {
            cachedVC.view.isHidden = false
            if targetWindow.contentViewController !== cachedVC {
                targetWindow.contentViewController = cachedVC
                if let size = cachedContentSize {
                    setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: size)
                }
            }
            installSizeObservers(for: cachedVC, window: targetWindow)
        } else {
            discardView()
            // The same plugin built again keeps its size.
            if cachedUnitID != unitID { cachedContentSize = nil }
            cachedUnitID = unitID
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
        discardView()
        cachedUnitID = unitID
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
        cachedViewController?.view.isHidden = true
        discardView()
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

    /// Lets go of the cached view. A themed one also leaves the window, so that its editor is destroyed.
    private func discardView(showing placeholder: NSView = NSView()) {
        clearSizeObservers()
        if themedDark != nil, let window {
            cachedViewController?.view.isHidden = true
            retiringView = cachedViewController?.view
            window.makeFirstResponder(nil)
            window.contentViewController = nil
            window.contentView = placeholder
        }
        cachedViewController = nil
        themedDark = nil
    }

    private var isSystemDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// A themed editor only reads its colours when it is created, so it is built again.
    private func appearanceChanged() {
        // A running request looks at the appearance again when it is done.
        guard viewRequestTask == nil, let themedDark, themedDark != isSystemDark,
              let window, let view = cachedViewController?.view else { return }
        guard window.contentViewController === cachedViewController else {
            discardView()
            return
        }
        viewRequestTask = Task { @MainActor [weak self, weak window, weak view] in
            while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, !Task.isCancelled else { return }
            self.viewRequestTask = nil
            guard let window, let view, self.themedDark != self.isSystemDark,
                  let unitID = self.cachedUnitID, let unit = self.themedUnit, ObjectIdentifier(unit) == unitID else { return }
            let typing = (window.firstResponder as? NSView)?.isDescendant(of: view) == true
            self.discardView(showing: Self.picture(of: view))
            self.attachViewController(for: unit, to: window, focus: typing)
        }
    }

    /// Stands in while the editor is built again.
    private static func picture(of view: NSView) -> NSView {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return NSView() }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        let picture = NSImageView(image: image)
        picture.imageAlignment = .alignTopLeft
        picture.imageScaling = .scaleNone
        return picture
    }

    private static func cocoaViewController(for unit: AudioUnit) -> NSViewController? {
        var size: UInt32 = 0
        guard AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, nil) == noErr,
              size >= MemoryLayout<AudioUnitCocoaViewInfo>.size else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioUnitCocoaViewInfo>.alignment)
        defer { raw.deallocate() }
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, raw, &size) == noErr else { return nil }
        let info = raw.load(as: AudioUnitCocoaViewInfo.self)
        let location = info.mCocoaAUViewBundleLocation.takeRetainedValue() as URL
        let name = info.mCocoaAUViewClass.takeRetainedValue() as String
        guard let bundle = Bundle(url: location), bundle.load(),
              let type = bundle.classNamed(name) as? NSObject.Type else { return nil }
        let factory = type.init()
        guard factory.responds(to: #selector(CocoaViewFactory.view(for:size:))),
              let view = unsafeBitCast(factory, to: (any CocoaViewFactory).self)
                .view(for: unit, size: NSSize(width: 640, height: 420)) else { return nil }
        let controller = NSViewController()
        controller.view = view
        // Assigning it to the window resizes the view, so note the editor's own size first.
        controller.preferredContentSize = view.frame.size
        return controller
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

    private func attachViewController(for audioUnit: AUAudioUnit, to targetWindow: NSWindow, focus: Bool = false) {
        viewRequestTask?.cancel()
        let expectedID = ObjectIdentifier(audioUnit)
        themedUnit = themedNode(audioUnit) == nil ? nil : audioUnit
        viewRequestTask = Task { @MainActor [weak self, weak targetWindow] in
            let node = self?.themedNode(audioUnit)
            var dark: Bool?
            var customVC: NSViewController?
            if let node {
                for _ in 0..<50 where self?.retiringView != nil { try? await Task.sleep(for: .milliseconds(20)) }
                guard let self, !Task.isCancelled, self.cachedUnitID == expectedID else { return }
                dark = self.isSystemDark
                let stale = self.retiringView
                if let stale, objc_getAssociatedObject(stale, &Self.nodeKey) as? AVAudioUnit === node {
                    // Still held somewhere: show it again, in its old colours.
                    customVC = NSViewController()
                    customVC?.view = stale
                } else {
                    // Not while another editor is still alive and may write the file.
                    if stale == nil { self.theme.apply(dark: self.isSystemDark) }
                    customVC = Self.cocoaViewController(for: node.audioUnit)
                }
            }
            if customVC == nil { customVC = await audioUnit.requestViewController() }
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
            // The view needs the node's AudioUnit for as long as it exists.
            if let node { objc_setAssociatedObject(resolvedVC.view, &Self.nodeKey, node, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
            self.cachedViewController = resolvedVC
            self.themedDark = dark
            let frame = targetWindow.frame
            self.isSyncingSize = true
            targetWindow.contentViewController = resolvedVC

            var targetSize = resolvedVC.preferredContentSize
            // Set only for a themed editor built again: the new view has the window's size, not the plugin's.
            let kept = self.cachedContentSize
            if let kept {
                targetSize = kept
            } else if targetSize.width < 100 || targetSize.height < 100 {
                let fitting = resolvedVC.view.fittingSize
                if fitting.width >= 100 && fitting.height >= 100 {
                    targetSize = fitting
                } else if resolvedVC.view.frame.width >= 100 && resolvedVC.view.frame.height >= 100 {
                    targetSize = resolvedVC.view.frame.size
                } else {
                    targetSize = NSSize(width: 640, height: 420)
                }
            }
            if kept != nil {
                // Keep the window, also one stopped at a screen edge.
                targetWindow.setFrame(frame, display: false)
                self.setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: targetSize, dragging: true)
            } else {
                self.setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: targetSize)
            }
            if focus { targetWindow.makeFirstResponder(resolvedVC.view) }
            // The plugin's real size is only known now.
            if self.isAtDefaultPosition {
                self.isAtDefaultPosition = false
                targetWindow.moveClearOfControlPanel()
            }
            self.installSizeObservers(for: resolvedVC, window: targetWindow)
            self.viewRequestTask = nil
            self.appearanceChanged()
        }
    }
}
