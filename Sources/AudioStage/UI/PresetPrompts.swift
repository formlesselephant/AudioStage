import AppKit

@MainActor
enum PresetPrompts {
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
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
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
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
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
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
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
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    static func show(_ error: any Error, title: String = "Preset Not Saved") {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
