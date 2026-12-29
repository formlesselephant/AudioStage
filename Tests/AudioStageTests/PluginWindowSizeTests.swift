import AppKit
import AVFAudio
import Testing
@testable import AudioStage

/// A stand-in editor shaped like a JUCE one: an outer view holding one that draws.
private final class FakeEditor: NSViewController {
    init(_ size: NSSize) {
        super.init(nibName: nil, bundle: nil)
        view = NSView(frame: NSRect(origin: .zero, size: size))
        let inner = NSView(frame: view.bounds)
        inner.autoresizingMask = [.width, .height]
        view.addSubview(inner)
    }

    required init?(coder: NSCoder) { nil }

    /// The plugin's own handle or scale menu: the inner view first, then the outer one.
    func resizeItself(to size: NSSize) {
        view.subviews[0].setFrameSize(size)
        view.setFrameSize(size)
    }
}

@MainActor
@Suite("Plugin window size", .serialized)
struct PluginWindowSizeTests {
    private func makeController() -> PluginWindowController {
        let controller = PluginWindowController(pin: WindowPin(isOn: false))
        controller.present = { _ in }
        return controller
    }

    private func unit() throws -> AUAudioUnit {
        try AUAudioUnit(componentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_LowPassFilter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    private func content(_ controller: PluginWindowController) -> NSSize {
        controller.window!.contentLayoutRect.size
    }

    private func plugin(_ controller: PluginWindowController) -> NSView? {
        controller.window?.contentView?.subviews.first
    }

    /// What a click in the bottom right corner lands on.
    private func corner(_ controller: PluginWindowController) -> NSView? {
        let container = controller.window!.contentView!
        let point = NSPoint(x: container.bounds.maxX - 8, y: container.bounds.maxY - 8)
        return container.hitTest(container.convert(point, to: container.superview))
    }

    @Test("A plugin that resizes itself keeps the window at its size, also after reopening")
    func pluginSized() async throws {
        let controller = makeController()
        let editor = FakeEditor(NSSize(width: 643, height: 384))
        controller.requestEditor = { _ in editor }
        let unit = try unit()
        controller.show(for: unit, title: "Fake")
        try await wait { plugin(controller) === editor.view }
        let window = try #require(controller.window)

        func expectMatch(_ width: CGFloat, _ height: CGFloat) {
            let size = NSSize(width: width, height: height)
            #expect(content(controller) == size)
            #expect(editor.view.frame.size == size)
            #expect(editor.view.subviews[0].frame.size == size)
            #expect(window.contentMinSize == size && window.contentMaxSize == size)
        }
        expectMatch(643, 384)
        editor.resizeItself(to: NSSize(width: 800, height: 500))
        expectMatch(800, 500)
        editor.resizeItself(to: NSSize(width: 480, height: 300))
        expectMatch(480, 300)

        _ = controller.windowShouldClose(window)
        #expect(editor.view.superview == nil)
        controller.show(for: unit, title: "Fake")
        expectMatch(480, 300)
        editor.resizeItself(to: NSSize(width: 700, height: 420))
        expectMatch(700, 420)
        #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
        #expect(corner(controller)?.isDescendant(of: editor.view) == true)
    }

    @Test("A themed editor is built again at the size the window was given")
    func windowSized() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AudioStageWindow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "ui.xml")
        try Data("<PARAM id=\"window_w\" value=\"700\"/>\n<PARAM id=\"window_h\" value=\"400\"/>\n".utf8).write(to: file)

        let controller = makeController()
        controller.theme = EqualizerTheme(settingsFile: file, folder: folder.appending(path: "Themes"))
        let node = AVAudioUnitEQ()
        let themed = try unit()
        controller.themedNode = { $0 === themed ? node : nil }
        var built = 0
        controller.makeThemedEditor = { _ in
            let values = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
                .split(separator: "\"").compactMap { Double($0) }
            built += 1
            return FakeEditor(NSSize(width: values[0], height: values[1]))
        }
        controller.show(for: themed, title: "Themed")
        try await wait { plugin(controller) != nil }
        let window = try #require(controller.window)
        #expect(content(controller) == NSSize(width: 700, height: 400))
        #expect(window.standardWindowButton(.zoomButton)?.isEnabled == true)
        #expect(corner(controller) === window.contentView)

        for size in [NSSize(width: 900, height: 500), NSSize(width: 620, height: 600)] {
            window.setContentSize(size)
            try await wait { plugin(controller)?.frame.size == size }
            #expect(content(controller) == size)
            #expect(window.contentView?.subviews.count == 1)
        }
        #expect(built == 3)

        // Closed before the rebuild: it happens on reopening.
        window.setContentSize(NSSize(width: 800, height: 450))
        _ = controller.windowShouldClose(window)
        controller.show(for: themed, title: "Themed")
        try await wait { plugin(controller)?.frame.size == NSSize(width: 800, height: 450) }
        #expect(built == 4)

        // Another plugin locks the window to its own size again.
        let other = FakeEditor(NSSize(width: 500, height: 320))
        controller.requestEditor = { _ in other }
        controller.show(for: try unit(), title: "Fake")
        try await wait { plugin(controller) === other.view }
        #expect(content(controller) == NSSize(width: 500, height: 320))
        #expect(window.contentMaxSize == NSSize(width: 500, height: 320))
        #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
    }
}
