import AppKit
import Testing
@testable import AudioStage

@Suite("Plugin window frame")
struct PluginWindowFrameTests {
    private let visible = NSRect(x: 0, y: 50, width: 1440, height: 850)
    private let chrome = NSSize(width: 0, height: 28)

    private func frame(_ width: CGFloat, _ height: CGFloat, from current: NSRect, dragging: Bool) -> NSRect {
        PluginWindowController.windowFrame(content: NSSize(width: width, height: height), chrome: chrome,
                                           current: current, visible: visible, dragging: dragging)
    }

    @Test("A corner drag stops at the screen edges with the top left corner fixed")
    func dragStopsAtEdges() {
        let current = NSRect(x: 700, y: 100, width: 600, height: 400)
        let result = frame(900, 700, from: current, dragging: true)
        #expect(result == NSRect(x: 700, y: 50, width: 740, height: 450))
    }

    @Test("Opening or scaling moves the window so that all of the plugin shows")
    func otherResizesMoveIntoView() {
        let current = NSRect(x: 700, y: 100, width: 600, height: 400)
        let result = frame(900, 700, from: current, dragging: false)
        #expect(result == NSRect(x: 540, y: 50, width: 900, height: 728))
    }

    @Test("A window already past an edge does not jump smaller")
    func dragPastEdge() {
        let current = NSRect(x: 100, y: -100, width: 600, height: 400)
        #expect(frame(600, 500, from: current, dragging: true) == current)
    }
}
