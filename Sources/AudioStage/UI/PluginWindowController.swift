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

/// The window's content view. It never resizes the plugin's view, which hangs at its top left.
private final class PluginContainerView: NSView {
    /// Keeps clicks from the plugin's own resize handle, which would fight the window's size.
    var locksCorner = false
    /// Stands in, stretched, while the window and the plugin differ in size.
    var picture: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let picture else { return }
            picture.frame = bounds
            addSubview(picture)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizesSubviews = false
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func host(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = []
        view.setFrameOrigin(.zero)
        addSubview(view, positioned: .below, relativeTo: picture)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        picture?.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if locksCorner {
            let local = convert(point, from: superview)
            let side = max(16, bounds.width * 0.02)
            if bounds.contains(local), local.x >= bounds.maxX - side, local.y >= bounds.maxY - side { return self }
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {}
}

@MainActor
final class PluginWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = NSWindow.FrameAutosaveName("AudioStagePluginWindow")

    private(set) var window: NSWindow?
    private let container = PluginContainerView(frame: .zero)
    private let pin: WindowPin
    private var viewRequestTask: Task<Void, Never>?

    /// Cache the requested NSViewController per live AUAudioUnit instance.
    /// JUCE AUv2 bridges return `nil` on a second `requestViewController()` call for the same AU,
    /// so we keep the VC cached for the lifetime of that AU instance while detaching it from the
    /// window on close to stop JUCE's 60fps CVDisplayLink repainting.
    private var cachedViewController: NSViewController?
    private var cachedUnitID: ObjectIdentifier?
    /// The plugin's own size. The window differs while it is stopped at a screen edge or being resized.
    private var cachedContentSize: NSSize?
    private var refitTask: Task<Void, Never>?
    private var resizeTask: Task<Void, Never>?
    /// The size the editor was last built for, so that one which cannot take it is not built again.
    private var askedSize: NSSize?

    /// Set for a unit whose colours follow the system.
    var themedNode: (AUAudioUnit) -> AVAudioUnit? = { _ in nil }
    var theme = EqualizerTheme()
    private weak var themedUnit: AUAudioUnit?
    /// The appearance the cached view was built for. Nil for every other plugin.
    /// A themed editor is built at any size, so its window is an ordinary resizable one.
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

    // Replaced by the tests, which use stand-in editors and show no window.
    var makeThemedEditor: (AVAudioUnit) -> NSViewController? = { PluginWindowController.cocoaViewController(for: $0.audioUnit) }
    var requestEditor: @MainActor (AUAudioUnit) async -> NSViewController? = { await $0.requestViewController() }
    var present: (NSWindow) -> Void = {
        NSApp.activate(ignoringOtherApps: true)
        $0.makeKeyAndOrderFront(nil)
    }

    init(pin: WindowPin) {
        self.pin = pin
        super.init()
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.rebuildIfNeeded() }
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
            rehost(cachedVC, in: targetWindow)
        } else {
            discardView(keepingPicture: cachedUnitID == unitID)
            // The same plugin built again keeps its size.
            if cachedUnitID != unitID { cachedContentSize = nil }
            cachedUnitID = unitID
            attachViewController(for: audioUnit, to: targetWindow)
        }

        present(targetWindow)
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
            rehost(cachedVC, in: targetWindow)
            return
        }
        discardView()
        cachedUnitID = unitID
        cachedContentSize = nil
        targetWindow.title = title
        attachViewController(for: audioUnit, to: targetWindow)
    }

    func hide() {
        detachView()
        window?.orderOut(nil)
    }

    func invalidateLoadedUnit() {
        viewRequestTask?.cancel()
        viewRequestTask = nil
        discardView()
        cachedUnitID = nil
        cachedContentSize = nil
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onWillHideOrResign()
        detachView()
        sender.orderOut(nil)
        onDidHide()
        return false
    }

    func windowDidResignKey(_ notification: Notification) {
        onWillHideOrResign()
    }

    /// The editor is built again once a resize has ended. Outside a live resize, as when zooming or
    /// tiling, that is when the size has stopped changing.
    func windowDidResize(_ notification: Notification) {
        guard !isSyncingSize, let window else { return }
        askedSize = nil
        guard themedDark != nil, let view = cachedViewController?.view else { return }
        if container.picture == nil, Self.differ(view.frame.size, container.bounds.size) {
            container.picture = Self.picture(of: view)
        }
        resizeTask?.cancel()
        guard !window.inLiveResize else { return }
        resizeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.rebuildIfNeeded()
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        resizeTask?.cancel()
        rebuildIfNeeded()
    }

    /// A window stopped at a screen edge shows the rest once it has been moved somewhere roomier.
    func windowDidMove(_ notification: Notification) {
        guard !isSyncingSize, themedDark == nil, refitTask == nil else { return }
        refitTask = Task { @MainActor [weak self] in
            // Not during the title bar drag, which would disturb the system's snapping.
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self else { return }
            self.refitTask = nil
            if self.themedDark == nil, let window = self.window, self.cachedViewController?.view.window === window,
               let size = self.cachedContentSize,
               window.contentLayoutRect.size != size {
                self.setWindowContentSizeKeepingTopLeft(window, contentSize: size, dragging: true)
            }
        }
    }

    // MARK: - Private

    private func ensureWindow(title: String) -> NSWindow {
        if let existing = window {
            return existing
        }

        // Most AUv2/JUCE plugins drive their own size (often with a locked aspect ratio) via their
        // internal corner resizer or UI scale menu and ignore external NSWindow border drags.
        // Their window is locked to that size, which prevents empty gray borders. It is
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
        newWindow.contentView = container
        apply(windowSized: false, to: newWindow)
        newWindow.contentMinSize = newWindow.contentLayoutRect.size
        newWindow.contentMaxSize = newWindow.contentLayoutRect.size

        pin.install(on: newWindow)

        window = newWindow
        return newWindow
    }

    private func apply(windowSized: Bool, to window: NSWindow) {
        container.locksCorner = windowSized
        window.standardWindowButton(.zoomButton)?.isEnabled = windowSized
        window.collectionBehavior = windowSized ? [.moveToActiveSpace, .fullScreenNone] : [.moveToActiveSpace]
        if windowSized {
            // The smallest size ZL Equalizer 2 opens at.
            window.contentMinSize = NSSize(width: 600, height: 345)
            window.contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    private func rehost(_ controller: NSViewController, in window: NSWindow) {
        controller.view.isHidden = false
        if controller.view.superview !== container {
            container.host(controller.view)
            if themedDark == nil, let size = cachedContentSize {
                setWindowContentSizeKeepingTopLeft(window, contentSize: size)
            }
        }
        installSizeObservers(for: controller, window: window)
        rebuildIfNeeded()
    }

    /// Takes the view out of the window but keeps it for the next opening.
    private func detachView() {
        viewRequestTask?.cancel()
        viewRequestTask = nil
        resizeTask?.cancel()
        clearSizeObservers()
        cachedViewController?.view.isHidden = true
        cachedViewController?.view.removeFromSuperview()
        container.picture = nil
    }

    /// Lets go of the cached view. A themed editor is destroyed by this.
    private func discardView(keepingPicture: Bool = false) {
        resizeTask?.cancel()
        clearSizeObservers()
        if let view = cachedViewController?.view {
            view.isHidden = true
            if themedDark != nil { retiringView = view }
            if view.window != nil { window?.makeFirstResponder(nil) }
            view.removeFromSuperview()
        }
        if !keepingPicture { container.picture = nil }
        cachedViewController = nil
        themedDark = nil
    }

    private var isSystemDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private static func differ(_ a: NSSize, _ b: NSSize) -> Bool {
        abs(a.width - b.width) >= 1 || abs(a.height - b.height) >= 1
    }

    private func isOutdated(_ view: NSView) -> Bool {
        themedDark != isSystemDark
            || Self.differ(view.frame.size, container.bounds.size)
            && askedSize.map { Self.differ($0, container.bounds.size) } != false
    }

    /// A themed editor only reads its colours and size when it is created, so it is built again.
    private func rebuildIfNeeded() {
        // A running request looks again when it is done.
        guard viewRequestTask == nil, let themedDark, let window, let view = cachedViewController?.view else { return }
        guard view.window === window else {
            if themedDark != isSystemDark { discardView() }
            return
        }
        guard isOutdated(view) else {
            container.picture = nil
            return
        }
        viewRequestTask = Task { @MainActor [weak self, weak window, weak view] in
            while !Task.isCancelled, NSEvent.pressedMouseButtons != 0 || window?.inLiveResize == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self, !Task.isCancelled else { return }
            self.viewRequestTask = nil
            guard let window, let view,
                  let unitID = self.cachedUnitID, let unit = self.themedUnit, ObjectIdentifier(unit) == unitID else { return }
            guard self.isOutdated(view) else {
                self.container.picture = nil
                return
            }
            let typing = (window.firstResponder as? NSView)?.isDescendant(of: view) == true
            if self.container.picture == nil { self.container.picture = Self.picture(of: view) }
            self.discardView(keepingPicture: true)
            self.attachViewController(for: unit, to: window, focus: typing)
        }
    }

    private static func picture(of view: NSView) -> NSView? {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        let picture = NSImageView(image: image)
        picture.imageScaling = .scaleAxesIndependently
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

        // Followed in the same run loop pass as the plugin's own change.
        preferredSizeObservation = vc.observe(\.preferredContentSize, options: [.new]) { [weak self, weak targetWindow, weak vc] _, change in
            guard let newSize = change.newValue else { return }
            // A remote editor may report from any thread.
            guard Thread.isMainThread else {
                Task { @MainActor [weak self, weak targetWindow, weak vc] in
                    guard let self, let targetWindow, let vc else { return }
                    self.handlePluginInitiatedResize(newSize, in: targetWindow, vc: vc)
                }
                return
            }
            MainActor.assumeIsolated {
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
                queue: nil
            ) { [weak self, weak targetWindow, weak vc, weak observedView] _ in
                MainActor.assumeIsolated {
                    guard let self, let targetWindow, let vc, let observedView else { return }
                    self.handlePluginInitiatedResize(observedView.frame.size, in: targetWindow, vc: vc,
                                                     byItsViews: true)
                }
            }
            frameObservers.append(token)
        }
    }

    nonisolated private static func isDragging() -> Bool {
        NSEvent.pressedMouseButtons & 1 != 0
    }

    private func handlePluginInitiatedResize(_ requestedSize: NSSize, in targetWindow: NSWindow, vc: NSViewController,
                                             byItsViews: Bool = false) {
        // Compared with the plugin's last size, not the window's, which the user may be changing.
        guard !isSyncingSize,
              cachedViewController === vc,
              requestedSize.width >= 100,
              requestedSize.height >= 100,
              cachedContentSize.map({ Self.differ($0, requestedSize) }) != false else {
            return
        }

        setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: requestedSize, dragging: Self.isDragging(),
                                           autoresizing: !byItsViews)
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

    private func setWindowContentSizeKeepingTopLeft(_ targetWindow: NSWindow, contentSize: NSSize, dragging: Bool = false,
                                                    autoresizing: Bool = true) {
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
        if themedDark == nil {
            targetWindow.contentMinSize = shown
            targetWindow.contentMaxSize = shown
        }
        targetWindow.setFrame(newFrame, display: true, animate: false)
        // The plugin keeps its size and hangs from the top, so a stopped window cuts off the bottom.
        if let view = cachedViewController?.view {
            // A plugin that is resizing its own views places the inner ones itself.
            let resizesSubviews = view.autoresizesSubviews
            view.autoresizesSubviews = resizesSubviews && autoresizing
            view.frame = NSRect(origin: .zero, size: contentSize)
            view.autoresizesSubviews = resizesSubviews
        }
    }

    private func attachViewController(for audioUnit: AUAudioUnit, to targetWindow: NSWindow, focus: Bool = false) {
        viewRequestTask?.cancel()
        let expectedID = ObjectIdentifier(audioUnit)
        themedUnit = themedNode(audioUnit) == nil ? nil : audioUnit
        viewRequestTask = Task { @MainActor [weak self, weak targetWindow] in
            let node = self?.themedNode(audioUnit)
            var dark: Bool?
            /// Set only for a themed editor built again: it is to have the window's size.
            var asked: NSSize?
            var customVC: NSViewController?
            if let node {
                for _ in 0..<50 where self?.retiringView != nil { try? await Task.sleep(for: .milliseconds(20)) }
                guard let self, !Task.isCancelled, self.cachedUnitID == expectedID else { return }
                dark = self.isSystemDark
                if self.cachedContentSize != nil { asked = self.container.bounds.size }
                let stale = self.retiringView
                if let stale, objc_getAssociatedObject(stale, &Self.nodeKey) as? AVAudioUnit === node {
                    // Still held somewhere: show it again, in its old colours and size.
                    customVC = NSViewController()
                    customVC?.view = stale
                } else {
                    // Not while another editor is still alive and may write the file.
                    if stale == nil { self.theme.apply(dark: self.isSystemDark, size: asked) }
                    customVC = self.makeThemedEditor(node)
                }
            }
            if customVC == nil {
                dark = nil
                customVC = await self?.requestEditor(audioUnit)
            }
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
            self.askedSize = asked
            self.apply(windowSized: dark != nil, to: targetWindow)
            self.container.host(resolvedVC.view)

            let size = dark == nil ? Self.openingSize(of: resolvedVC) : resolvedVC.view.frame.size
            // A rebuilt editor of the right size leaves the window alone, also one that is tiled.
            if asked == nil || dark == nil || Self.differ(size, self.container.bounds.size) {
                self.setWindowContentSizeKeepingTopLeft(targetWindow, contentSize: size)
            } else {
                self.cachedContentSize = size
            }
            // For a themed editor the call below decides, as the window may have changed again meanwhile.
            if dark == nil { self.container.picture = nil }
            if focus { targetWindow.makeFirstResponder(resolvedVC.view) }
            // The plugin's real size is only known now.
            if self.isAtDefaultPosition {
                self.isAtDefaultPosition = false
                targetWindow.moveClearOfControlPanel()
            }
            self.installSizeObservers(for: resolvedVC, window: targetWindow)
            self.viewRequestTask = nil
            self.rebuildIfNeeded()
        }
    }

    private static func openingSize(of controller: NSViewController) -> NSSize {
        [controller.preferredContentSize, controller.view.fittingSize, controller.view.frame.size]
            .first { $0.width >= 100 && $0.height >= 100 } ?? NSSize(width: 640, height: 420)
    }
}
