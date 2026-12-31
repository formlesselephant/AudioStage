import Foundation

/// The part of the sound that belongs to a headphone. Gains and enablement stay with the DAC.
struct PresetSettings: Codable, Equatable, Sendable {
    /// Nil and the explicit None sentinel both mean no plugin. Stored normalized to nil.
    var pluginID: String?
    var spatialModeRaw: String
    var surroundSound: SurroundSound
    var isCenterFocusEnabled: Bool
    var movingSpeakers: Bool?
    var musicBRIRFilename: String?
    var atmosBRIRFilename: String?
    var musicBRIRRoomTailRaw: String
    var atmosBRIRRoomTailRaw: String

    init(_ profile: DeviceAudioProfile) {
        pluginID = profile.selectedPluginID == AUStateStore.nonePluginSentinel ? nil : profile.selectedPluginID
        spatialModeRaw = profile.spatialModeRaw
        surroundSound = profile.surroundSound
        isCenterFocusEnabled = profile.isCenterFocusEnabled
        movingSpeakers = profile.movingSpeakers
        musicBRIRFilename = profile.musicBRIRFilename
        atmosBRIRFilename = profile.atmosBRIRFilename
        musicBRIRRoomTailRaw = profile.musicBRIRRoomTailRaw
        atmosBRIRRoomTailRaw = profile.atmosBRIRRoomTailRaw
    }

    /// Keeps the DAC's own gains.
    func applied(to profile: DeviceAudioProfile) -> DeviceAudioProfile {
        var result = profile
        result.selectedPluginID = pluginID ?? AUStateStore.nonePluginSentinel
        result.spatialModeRaw = spatialModeRaw
        result.surroundSound = surroundSound
        result.isCenterFocusEnabled = isCenterFocusEnabled
        result.movingSpeakers = movingSpeakers
        result.musicBRIRFilename = musicBRIRFilename
        result.atmosBRIRFilename = atmosBRIRFilename
        result.musicBRIRRoomTailRaw = musicBRIRRoomTailRaw
        result.atmosBRIRRoomTailRaw = atmosBRIRRoomTailRaw
        return result
    }
}

struct HeadphonePreset {
    let id: UUID
    var name: String
    /// Changes on every save, so another DAC can tell that its untouched copy is out of date.
    var revision: UUID
    var settings: PresetSettings
    var pluginState: [String: Any]?
}

/// Which preset a DAC last used, and whether its working copy has moved away from it.
struct PresetLink: Codable, Equatable {
    var presetID: UUID?
    var revision: UUID?
    var settingsEdited = false
    var pluginEdited = false

    var isEdited: Bool { settingsEdited || pluginEdited }

    init(_ preset: HeadphonePreset? = nil) {
        presetID = preset?.id
        revision = preset?.revision
    }
}

/// One file per preset. The DAC's own profile and plugin state remain the working copy.
@MainActor
final class PresetLibrary {
    enum Failure: LocalizedError {
        case emptyName, missing, unreadable, write
        case pluginStateUnavailable, notAnArchive

        var errorDescription: String? {
            switch self {
            case .emptyName: "Enter a name for the preset."
            case .missing: "This preset no longer exists."
            case .unreadable: "The preset file could not be read."
            case .write: "The preset could not be saved."
            case .pluginStateUnavailable: "The plugin's current settings are not available yet. Open the plugin and try again."
            case .notAnArchive: "This file was not exported from AudioStage."
            }
        }
    }

    private struct Header: Codable {
        var version = 1
        let id: UUID
        let name: String
        let revision: UUID
        var settings: PresetSettings
    }

    let directory: URL
    private(set) var presets: [HeadphonePreset] = []

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "AudioStage/HeadphonePresets", directoryHint: .isDirectory)) {
        self.directory = directory
        reload()
    }

    /// Files that cannot be read stay on disk untouched and are simply not listed.
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        presets = files.filter { $0.pathExtension == "plist" }.compactMap(Self.read)
        sort()
    }

    func preset(_ id: UUID?) -> HeadphonePreset? {
        guard let id else { return nil }
        return presets.first { $0.id == id }
    }

    func create(name: String, settings: PresetSettings, pluginState: [String: Any]?) throws -> HeadphonePreset {
        let preset = HeadphonePreset(id: UUID(), name: try uniqueName(name, excluding: nil), revision: UUID(),
                                     settings: settings, pluginState: pluginState)
        try write(preset)
        presets.append(preset)
        sort()
        return preset
    }

    func update(_ id: UUID, settings: PresetSettings, pluginState: [String: Any]?) throws -> HeadphonePreset {
        try change(id) {
            $0.settings = settings
            $0.pluginState = pluginState
            $0.revision = UUID()
        }
    }

    @discardableResult
    func rename(_ id: UUID, to name: String) throws -> HeadphonePreset {
        let unique = try uniqueName(name, excluding: id)
        return try change(id) { $0.name = unique }
    }

    /// Recoverable: the file goes to the Trash.
    func delete(_ id: UUID) throws {
        guard preset(id) != nil else { throw Failure.missing }
        try FileManager.default.trashItem(at: url(id), resultingItemURL: nil)
        presets.removeAll { $0.id == id }
    }

    private func change(_ id: UUID, _ body: (inout HeadphonePreset) -> Void) throws -> HeadphonePreset {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { throw Failure.missing }
        var next = presets[index]
        body(&next)
        try write(next)
        presets[index] = next
        sort()
        return next
    }

    private func sort() {
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func uniqueName(_ raw: String, excluding id: UUID?) throws -> String {
        let base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { throw Failure.emptyName }
        let taken = Set(presets.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    private func url(_ id: UUID) -> URL { directory.appending(path: "\(id.uuidString).plist") }

    // MARK: - Moving to Another Mac

    private static let archiveFormat = "AudioStage Headphone Presets"

    /// The whole library in one file. Rooms are referred to by name, never copied.
    func archive() throws -> Data {
        let items = try presets.map(Self.item)
        let archive: [String: Any] = ["format": Self.archiveFormat, "version": 1, "presets": items]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
        else { throw Failure.write }
        return data
    }

    /// Adds without replacing anything. A preset that is already here unchanged is left alone.
    func restore(_ data: Data) throws -> (added: [HeadphonePreset], unreadable: Int) {
        guard let archive = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              archive["format"] as? String == Self.archiveFormat, archive["version"] as? Int == 1,
              let items = archive["presets"] as? [Any] else { throw Failure.notAnArchive }
        var added: [HeadphonePreset] = [], unreadable = 0
        do {
            for item in items {
                guard let item = item as? [String: Any], var preset = Self.parse(item) else { unreadable += 1; continue }
                if presets.contains(where: { $0.revision == preset.revision }) { continue }
                // A damaged file is hidden from the list but still holds its name on disk.
                if FileManager.default.fileExists(atPath: url(preset.id).path) {
                    preset = HeadphonePreset(id: UUID(), name: preset.name, revision: preset.revision,
                                             settings: preset.settings, pluginState: preset.pluginState)
                }
                preset.name = try uniqueName(preset.name, excluding: nil)
                try write(preset)
                presets.append(preset)
                added.append(preset)
            }
        } catch {
            // All or nothing. Only files this call has just created are taken back.
            for preset in added { try? FileManager.default.removeItem(at: url(preset.id)) }
            let ids = Set(added.map(\.id))
            presets.removeAll { ids.contains($0.id) }
            throw error
        }
        sort()
        return (added, unreadable)
    }

    private static func item(_ preset: HeadphonePreset) throws -> [String: Any] {
        let header = Header(id: preset.id, name: preset.name, revision: preset.revision, settings: preset.settings)
        guard let encoded = try? PropertyListEncoder().encode(header),
              var item = (try? PropertyListSerialization.propertyList(from: encoded, format: nil)) as? [String: Any]
        else { throw Failure.write }
        if let state = preset.pluginState {
            guard PropertyListSerialization.propertyList(state, isValidFor: .binary) else { throw Failure.write }
            item["pluginState"] = state
        }
        return item
    }

    private func write(_ preset: HeadphonePreset) throws {
        let item = try Self.item(preset)
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: item, format: .binary, options: 0)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url(preset.id), options: .atomic)
        } catch { throw Failure.write }
    }

    private static func read(_ url: URL) -> HeadphonePreset? {
        guard let data = try? Data(contentsOf: url),
              let item = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let preset = parse(item), url.deletingPathExtension().lastPathComponent == preset.id.uuidString
        else { return nil }
        return preset
    }

    private static func parse(_ item: [String: Any]) -> HeadphonePreset? {
        var plain = item
        plain["pluginState"] = nil
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plain, format: .binary, options: 0),
              var header = try? PropertyListDecoder().decode(Header.self, from: data), header.version == 1,
              SpatialMode.stored(header.settings.spatialModeRaw) != nil,
              BRIRRoomTail(rawValue: header.settings.musicBRIRRoomTailRaw) != nil,
              BRIRRoomTail(rawValue: header.settings.atmosBRIRRoomTailRaw) != nil
        else { return nil }
        if SpatialMode.isLegacy(header.settings.spatialModeRaw) {
            header.settings.spatialModeRaw = SpatialMode.surround714.rawValue
            header.settings.surroundSound = .focused
        }
        let state = item["pluginState"] as? [String: Any]
        // A plugin without its state would silently load flat. Treat it as damaged instead.
        guard header.settings.pluginID == nil || state != nil else { return nil }
        return HeadphonePreset(id: header.id, name: header.name, revision: header.revision,
                               settings: header.settings, pluginState: state)
    }
}
