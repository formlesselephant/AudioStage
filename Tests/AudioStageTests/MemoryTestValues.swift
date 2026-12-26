import Foundation
@testable import AudioStage

// A fresh instance per test; share it only when reopening a store in that test.
@MainActor
final class MemoryTestValues: StoreValues {
    private var entries: [String: Any] = [:]

    func object(forKey key: String) -> Any? { entries[key] }
    func data(forKey key: String) -> Data? { entries[key] as? Data }
    func string(forKey key: String) -> String? { entries[key] as? String }
    func stringArray(forKey key: String) -> [String]? { entries[key] as? [String] }
    func bool(forKey key: String) -> Bool { entries[key] as? Bool ?? false }
    func float(forKey key: String) -> Float { entries[key] as? Float ?? 0 }
    func set(_ value: Any?, forKey key: String) { entries[key] = value }
    func set(_ value: Bool, forKey key: String) { entries[key] = value }
    func set(_ value: Float, forKey key: String) { entries[key] = value }
    func removeObject(forKey key: String) { entries[key] = nil }
}
