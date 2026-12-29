import AudioToolbox
import Foundation

/// Light and dark colours, and the editor size, for ZL Equalizer 2. The plugin reads its settings file
/// only while creating its editor, so call `apply` when no editor exists. Failures leave the file alone.
struct EqualizerTheme {
    /// Shared with every other app that hosts the plugin.
    var settingsFile = URL.libraryDirectory.appending(path: "ZL Audio/ZL Equalizer 2/ui.xml")
    var folder = URL.applicationSupportDirectory.appending(path: "AudioStage/PluginThemes", directoryHint: .isDirectory)

    static func hosts(_ component: AudioComponentDescription) -> Bool {
        component.componentType == kAudioUnitType_Effect
            && component.componentSubType == 0x45717532          // 'Equ2'
            && component.componentManufacturer == 0x5A6C6975     // 'Zliu'
    }

    private static let ids = ["text", "background", "shadow", "glow", "pre", "post", "side", "grid", "collision"]
        .flatMap { name in ["r", "g", "b", "o"].map { "\(name)_\($0)" } }

    private static let lightDefaults = defaults(["background": [246, 248, 247], "text": [38, 72, 67],
                                                 "shadow": [218, 226, 224], "glow": [255, 255, 255]])
    private static let darkDefaults = defaults(["background": [20, 16, 9], "text": [247, 246, 244],
                                                "shadow": [0, 0, 0], "glow": [70, 66, 62]])

    private static func defaults(_ colours: [String: [Int]]) -> [String: String] {
        var result: [String: String] = [:]
        for (name, rgb) in colours {
            for (channel, value) in zip(["r", "g", "b"], rgb) { result["\(name)_\(channel)"] = "\(value).0" }
        }
        return result
    }

    func apply(dark: Bool, size: NSSize? = nil) {
        let file = settingsFile.resolvingSymlinksInPath()
        guard let before = read(file) else { return }
        do {
            var wanted: [String: String] = [:]
            let current = colours(in: before)
            if let isDark = Self.isDark(current) {
                // Keep what the file holds now, including edits made inside the plugin.
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if saved(dark: isDark) != current {
                    try Data(document(current).utf8).write(to: themeFile(dark: isDark), options: .atomic)
                }
                if isDark != dark {
                    wanted = saved(dark: dark)
                        ?? current.merging(dark ? Self.darkDefaults : Self.lightDefaults) { $1 }
                }
            }
            if let size {
                wanted["window_w"] = "\(Int(size.width.rounded()))"
                wanted["window_h"] = "\(Int(size.height.rounded()))"
            }
            var text = before
            for (id, value) in wanted {
                if let range = valueRange(of: id, in: text) { text.replaceSubrange(range, with: value) }
            }
            guard text != before else { return }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let original = folder.appending(path: "ZL Equalizer 2 Original ui.xml")
            if !FileManager.default.fileExists(atPath: original.path) {
                try FileManager.default.copyItem(at: file, to: original)
            }
            try Data(text.utf8).write(to: file, options: .atomic)
        } catch {}
    }

    private func themeFile(dark: Bool) -> URL {
        folder.appending(path: "ZL Equalizer 2 \(dark ? "Dark" : "Light").xml")
    }

    private func saved(dark: Bool) -> [String: String]? {
        guard let text = read(themeFile(dark: dark)) else { return nil }
        let values = colours(in: text)
        return Self.isDark(values) == dark ? values : nil
    }

    private func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).flatMap { String(validating: $0, as: UTF8.self) }
    }

    private func valueRange(of id: String, in text: String) -> Range<String.Index>? {
        guard let tag = text.range(of: "<PARAM id=\"\(id)\" value=\""),
              let end = text.range(of: "\"", range: tag.upperBound..<text.endIndex) else { return nil }
        return tag.upperBound..<end.lowerBound
    }

    private func colours(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        for id in Self.ids {
            if let range = valueRange(of: id, in: text) { result[id] = String(text[range]) }
        }
        return result
    }

    /// Nil without a readable background colour.
    private static func isDark(_ colours: [String: String]) -> Bool? {
        let rgb = ["r", "g", "b"].compactMap { colours["background_\($0)"].flatMap(Double.init) }
        guard rgb.count == 3 else { return nil }
        return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2] < 128
    }

    private func document(_ colours: [String: String]) -> String {
        let lines = Self.ids.compactMap { id in colours[id].map { "  <PARAM id=\"\(id)\" value=\"\($0)\"/>\n" } }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\n<UISetting>\n\(lines.joined())</UISetting>\n"
    }
}
