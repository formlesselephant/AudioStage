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
            #expect(!panel.styleMask.contains(.titled))
            #expect(panel.canBecomeKey)
            #expect(panel.contentLayoutRect.width == 260)
            #expect(panel.contentLayoutRect.height > 260)
            let glass = try #require(panel.contentView as? NSGlassEffectView)
            glass.layoutSubtreeIfNeeded()
            let stack = try #require(glass.contentView as? NSStackView)
            let details = try #require(stack.arrangedSubviews.first as? NSStackView)
            let icon = try #require(details.arrangedSubviews.first as? NSImageView)
            #expect(icon.image != nil)
            let buttons = try #require(stack.arrangedSubviews.last as? NSStackView)
            let items = buttons.arrangedSubviews.compactMap { $0 as? NSButton }
            let allow = try #require(items.first { $0.title == "Allow Output Once" })
            let keep = try #require(items.first { $0.title == "Keep Muted" })
            #expect(buttons.orientation == .vertical)
            #expect(keep.frame.width == 228 && allow.frame.width == 228)
            #expect(!keep.frame.intersects(allow.frame))
            #expect(panel.initialFirstResponder === keep)
            #expect(panel.defaultButtonCell === keep.cell)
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

    @MainActor @Test func longDeviceNameExpandsMessageWithoutCoveringControls() throws {
        _ = NSApplication.shared
        let name = String(repeating: "Long Output Device ", count: 5)
        let short = VolumeWarningPanel(deviceName: "DAC") { _ in }
        let panel = VolumeWarningPanel(deviceName: name) { _ in }
        defer { panel.close(); short.close() }
        let glass = try #require(panel.contentView as? NSGlassEffectView)
        glass.layoutSubtreeIfNeeded()
        let stack = try #require(glass.contentView as? NSStackView)
        let details = try #require(stack.arrangedSubviews.first as? NSStackView)
        let message = try #require(details.arrangedSubviews.last as? NSTextField)
        let buttons = try #require(stack.arrangedSubviews.last)
        #expect(message.stringValue.contains(name))
        #expect(panel.frame.height > short.frame.height)
        #expect(panel.frame.width == short.frame.width)
        #expect(!details.frame.intersects(buttons.frame))
        #expect(stack.bounds.contains(buttons.frame))
        // NSTextField has 2 pt of horizontal drawing inset on either side of its
        // alignment rect. Check the constrained label and the full drawing area.
        #expect(details.bounds.contains(message.alignmentRect(forFrame: message.frame)))
        #expect(stack.bounds.contains(stack.convert(message.bounds, from: message)))
        #expect(!stack.convert(message.bounds, from: message).intersects(buttons.frame))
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
