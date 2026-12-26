import Darwin
import Foundation
import Testing

// Tests only. An explicitly supplied root must be the runner's private TMPDIR.
// Under ordinary SwiftPM use the OS-provided temporary directory, never app support.
enum IsolatedFixture {
    private static func checkedDirectory(_ url: URL) throws -> stat {
        var info = stat()
        try #require(url.resolvingSymlinksInPath().path == url.path)
        try #require(lstat(url.path, &info) == 0)
        try #require((info.st_mode & S_IFMT) == S_IFDIR)
        try #require(info.st_uid == geteuid())
        try #require((info.st_mode & 0o022) == 0)
        return info
    }

    private static func clean(_ dir: URL, identity: stat) throws {
        let now = try checkedDirectory(dir)
        try #require(now.st_dev == identity.st_dev && now.st_ino == identity.st_ino)
        for item in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            var info = stat()
            try #require(lstat(item.path, &info) == 0)
            try #require(info.st_dev == now.st_dev && info.st_uid == now.st_uid)
            if (info.st_mode & S_IFMT) == S_IFDIR {
                try clean(item, identity: info)
            } else {
                try #require((info.st_mode & S_IFMT) == S_IFREG && info.st_nlink == 1)
                try #require(unlink(item.path) == 0)
            }
        }
        try #require(rmdir(dir.path) == 0)
    }

    static func withDirectory(_ body: (URL) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        let parent: URL
        if let configured = env["AUDIOSTAGE_TEST_TMP"] {
            try #require(configured.hasPrefix("/") && configured == env["TMPDIR"])
            parent = URL(fileURLWithPath: configured, isDirectory: true)
            try #require(parent.path == configured)
        } else {
            parent = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        }
        let parentInfo = try checkedDirectory(parent)
        let dir = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try #require(mkdir(dir.path, 0o700) == 0)
        let identity = try checkedDirectory(dir)
        try #require(identity.st_dev == parentInfo.st_dev && (identity.st_mode & 0o777) == 0o700)
        defer {
            do { try clean(dir, identity: identity) }
            catch { Issue.record(error) }
        }
        try body(dir)
    }
}
