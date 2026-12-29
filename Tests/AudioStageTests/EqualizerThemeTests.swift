import Foundation
import Testing
@testable import AudioStage

@Suite("Equalizer theme")
struct EqualizerThemeTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "AudioStageTheme-\(UUID().uuidString)")
    private var theme: EqualizerTheme {
        EqualizerTheme(settingsFile: folder.appending(path: "ui.xml"), folder: folder.appending(path: "Themes"))
    }

    private static let userSettings = settings([
        "background_b": "9.0", "background_g": "16.0", "background_r": "20.0", "colour_map_1_idx": "1.0",
        "pre_o": "0.199999988079071", "text_b": "244.0", "text_g": "246.0", "text_r": "247.0", "window_w": "706"
    ])

    private static func settings(_ values: [String: String]) -> String {
        let lines = values.sorted { $0.key < $1.key }.map { "  <PARAM id=\"\($0.key)\" value=\"\($0.value)\"/>\r\n" }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\r\n\r\n<UISetting>\r\n\(lines.joined())</UISetting>\r\n"
    }

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: theme.settingsFile)
    }

    private func text(_ path: String) -> String? {
        (try? Data(contentsOf: folder.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test("First use keeps the user's colours and an untouched copy, and changes only colour values")
    func firstUse() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(Self.userSettings)
        theme.apply(dark: false)
        #expect(text("Themes/ZL Equalizer 2 Original ui.xml") == Self.userSettings)
        #expect(text("Themes/ZL Equalizer 2 Dark.xml")?.contains("id=\"background_r\" value=\"20.0\"") == true)
        #expect(text("Themes/ZL Equalizer 2 Dark.xml")?.contains("window_w") == false)
        var expected = Self.userSettings
        for (id, old, new) in [("background_b", "9.0", "247.0"), ("background_g", "16.0", "248.0"),
                               ("background_r", "20.0", "246.0"), ("text_b", "244.0", "67.0"),
                               ("text_g", "246.0", "72.0"), ("text_r", "247.0", "38.0")] {
            expected = expected.replacingOccurrences(of: "\"\(id)\" value=\"\(old)\"", with: "\"\(id)\" value=\"\(new)\"")
        }
        #expect(text("ui.xml") == expected)

        theme.apply(dark: true)
        #expect(text("ui.xml") == Self.userSettings)
    }

    @Test("Edits made inside the plugin stay with the matching theme")
    func edits() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(Self.userSettings)
        theme.apply(dark: false)
        let edited = try #require(text("ui.xml")).replacingOccurrences(of: "value=\"72.0\"", with: "value=\"90.0\"")
        try write(edited)
        theme.apply(dark: true)
        #expect(text("ui.xml") == Self.userSettings)
        theme.apply(dark: false)
        #expect(text("ui.xml") == edited)
        #expect(text("Themes/ZL Equalizer 2 Original ui.xml") == Self.userSettings)
    }

    @Test("A light first use gets the default dark colours")
    func lightUser() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(Self.settings(["background_b": "250.0", "background_g": "250.0", "background_r": "250.0"]))
        theme.apply(dark: true)
        #expect(text("ui.xml") == Self.settings(["background_b": "9.0", "background_g": "16.0", "background_r": "20.0"]))
    }

    @Test("A missing or damaged settings file is left alone")
    func unusableFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        theme.apply(dark: false)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        for damaged in ["not xml", Self.settings(["background_r": "20.0", "text_r": "247.0"])] {
            try write(damaged)
            theme.apply(dark: false)
            #expect(text("ui.xml") == damaged)
            #expect(!FileManager.default.fileExists(atPath: theme.folder.path))
        }
    }

    @Test("The editor size is written with and without a colour change, and nothing else moves")
    func size() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = Self.userSettings.replacingOccurrences(
            of: "</UISetting>", with: "  <PARAM id=\"window_h\" value=\"409\"/>\r\n</UISetting>")
        try write(file)
        theme.apply(dark: true, size: NSSize(width: 900, height: 560))
        let resized = file.replacingOccurrences(of: "value=\"706\"", with: "value=\"900\"")
            .replacingOccurrences(of: "value=\"409\"", with: "value=\"560\"")
        #expect(text("ui.xml") == resized)
        #expect(text("Themes/ZL Equalizer 2 Original ui.xml") == file)

        theme.apply(dark: false, size: NSSize(width: 620, height: 620))
        let both = try #require(text("ui.xml"))
        #expect(both.contains("id=\"window_w\" value=\"620\"") && both.contains("id=\"window_h\" value=\"620\""))
        #expect(both.contains("id=\"background_r\" value=\"246.0\""))

        // Without colours to judge the size still counts, and without the size values nothing does.
        let bare = Self.settings(["window_h": "400", "window_w": "700"])
        try write(bare)
        theme.apply(dark: true, size: NSSize(width: 800, height: 500))
        #expect(text("ui.xml") == Self.settings(["window_h": "500", "window_w": "800"]))
        try write("not xml")
        theme.apply(dark: true, size: NSSize(width: 800, height: 500))
        #expect(text("ui.xml") == "not xml")
    }
}
