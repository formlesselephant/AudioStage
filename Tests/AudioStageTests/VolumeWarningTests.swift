import AppKit
import Testing
@testable import AudioStage

@Suite("Volume warning")
struct VolumeWarningTests {
    @MainActor @Test func hiddenPanelIsNonactivatingAndConsentIsSingleUse() throws {
        _ = NSApplication.shared
        for action in ["Keep Muted", "Allow Output Once", "Close", "Escape"] {
            var results: [Bool] = []
            let panel = VolumeWarningPanel(deviceName: "Offline DAC") { results.append($0) }
            #expect(panel.styleMask.contains(.nonactivatingPanel))
            #expect(!panel.isVisible)
            #expect(panel.contentLayoutRect.width >= 392)
            #expect(panel.contentLayoutRect.height > 110)
            let stack = try #require(panel.contentView as? NSStackView)
            let buttons = try #require(stack.arrangedSubviews.last as? NSStackView)
            let items = buttons.arrangedSubviews.compactMap { $0 as? NSButton }
            let allow = try #require(items.first { $0.title == "Allow Output Once" })
            let keep = try #require(items.first { $0.title == "Keep Muted" })
            #expect(keep.keyEquivalent == "\r")
            #expect(allow.keyEquivalent.isEmpty)
            #expect(results.isEmpty)
            switch action {
            case "Close": panel.close()
            case "Escape": panel.cancelOperation(nil)
            case "Keep Muted": keep.performClick(nil)
            default: allow.performClick(nil)
            }
            panel.close()
            allow.performClick(nil)
            #expect(results == [action == "Allow Output Once"])
        }
    }

    @Test func warningNeverEntersModalLoopOrForcesActivation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("Sources/AudioStage/App/AppController.swift"), encoding: .utf8)
        let start = try #require(app.range(of: "private func showVolumeWarning()"))
        let end = try #require(app.range(of: "private func toggleDeviceTakeover()"))
        let panel = try String(contentsOf: root.appendingPathComponent("Sources/AudioStage/UI/VolumeWarningPanel.swift"), encoding: .utf8)
        let presentation = String(app[start.lowerBound..<end.lowerBound]) + panel
        #expect(!presentation.contains("runModal("))
        #expect(!presentation.contains("NSApp.activate("))
        #expect(!app.contains("NSApp.abortModal("))
    }
}
