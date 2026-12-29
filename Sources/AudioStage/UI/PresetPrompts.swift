import AppKit

/// A modal needs the app active, which would leave an open window of ours in front afterwards.
/// Wrap a flow of several modals in one call, so the app in front before the first one gets it back.
@MainActor
final class FocusReturn {
    private let activate: @MainActor () -> () -> Void
    private var depth = 0
    private var restore: (() -> Void)?

    /// `activate` brings the app forward and returns the way back.
    init(activate: @escaping @MainActor () -> () -> Void = FocusReturn.activateApp) {
        self.activate = activate
    }

    func callAsFunction<T>(_ flow: () throws -> T) rethrows -> T {
        depth += 1
        defer {
            depth -= 1
            if depth == 0 {
                let back = restore
                restore = nil
                back?()
            }
        }
        return try flow()
    }

    func modal<T>(_ run: () -> T) -> T {
        self {
            let back = activate()
            if restore == nil { restore = back }
            return run()
        }
    }

    private static func activateApp() -> () -> Void {
        let front = NSWorkspace.shared.frontmostApplication
        let key = NSApp.keyWindow
        NSApp.activate(ignoringOtherApps: true)
        return {
            if let front, front != .current {
                NSApp.yieldActivation(to: front)
                front.activate()
            } else if let key, key.isVisible {
                key.makeKeyAndOrderFront(nil)
            }
        }
    }
}

@MainActor
enum PresetPrompts {
    static let focus = FocusReturn()

    enum Leaving { case save, discard, cancel }

    static func name(title: String, initial: String, action: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: initial)
        field.placeholderString = "Headphone name"
        field.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard focus.modal(alert.runModal) == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// `name` is nil when the current settings do not belong to a preset yet.
    static func leaving(_ name: String?) -> Leaving {
        let alert = NSAlert()
        alert.messageText = name.map { "Save changes to “\($0)”?" } ?? "Save the current settings as a preset?"
        alert.informativeText = "They will be replaced if you don't save them."
        alert.addButton(withTitle: name == nil ? "Save…" : "Save")
        alert.addButton(withTitle: "Cancel")
        let discard = alert.addButton(withTitle: "Don't Save")
        discard.hasDestructiveAction = true
        switch focus.modal(alert.runModal) {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    static func confirmDelete(_ name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete “\(name)”?"
        alert.informativeText = "The preset moves to the Trash. What you hear now does not change."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return focus.modal(alert.runModal) == .alertFirstButtonReturn
    }

    static func imported(_ count: Int, unreadable: Int, missing: [String]) {
        let alert = NSAlert()
        alert.messageText = switch count {
        case 0: "No New Presets"
        case 1: "Imported 1 Preset"
        default: "Imported \(count) Presets"
        }
        var lines: [String] = []
        if count == 0 && unreadable == 0 { lines.append("Everything in this file is already here.") }
        if unreadable > 0 { lines.append("\(unreadable) could not be read.") }
        if !missing.isEmpty { lines.append("Not on this Mac · \(missing.joined(separator: ", ")). Add them before using these presets.") }
        alert.informativeText = lines.joined(separator: "\n")
        _ = focus.modal(alert.runModal)
    }

    static func show(_ error: any Error, title: String = "Preset Not Saved") {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        _ = focus.modal(alert.runModal)
    }
}
