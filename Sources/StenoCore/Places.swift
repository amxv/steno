import Foundation

/// Everything outside its own process that a copy of steno reads, writes or takes over.
///
/// Only the installed app's bundle identifier gets the user's. Any other build is a test copy: it keeps
/// its files in a folder of its own, and leaves the shortcut, clipboard, microphone, sound, Keychain and
/// login item alone. The identifier decides, not a setting, so nobody can forget it.
public struct Places: Sendable {
    public static let installedID = "com.amxv.steno"
    public static let current = Places(bundleID: Bundle.main.bundleIdentifier, bundle: Bundle.main.bundleURL)

    /// Nil for the user's steno.
    public let testFolder: URL?
    public var isTestCopy: Bool { testFolder != nil }

    public init(bundleID: String?, bundle: URL, temporary: URL = .temporaryDirectory) {
        guard bundleID != Self.installedID else {
            testFolder = nil
            return
        }
        // Beside the app, so that every checkout has its own. A bare binary has no place of its own.
        let parent = bundle.pathExtension == "app" ? bundle.deletingLastPathComponent() : temporary
        testFolder = parent.appending(path: "steno-test-data", directoryHint: .isDirectory)
    }

    private func place(_ name: String, or users: URL) -> URL {
        testFolder?.appending(path: name, directoryHint: .isDirectory) ?? users
    }

    public var support: URL { place("support", or: .applicationSupportDirectory.appending(path: "steno", directoryHint: .isDirectory)) }
    public var temporary: URL { place("tmp", or: .temporaryDirectory) }
    public var movies: URL { place("movies", or: .moviesDirectory.appending(path: "steno", directoryHint: .isDirectory)) }
    public var music: URL { place("music", or: .musicDirectory.appending(path: "steno", directoryHint: .isDirectory)) }
    public var downloads: URL { place("downloads", or: .downloadsDirectory) }
    /// Where the user's steno is installed. Nil for a test copy, which runs from wherever it was built.
    public var installedApp: URL? {
        isTestCopy ? nil : .homeDirectory.appending(path: "Applications/steno.app", directoryHint: .isDirectory)
    }
    /// One running copy for each set of places.
    public var lock: URL { testFolder?.appending(path: "steno.lock") ?? URL(filePath: "/tmp/steno-\(getuid()).lock") }
    /// Always in the user's temporary folder, because a socket's path may only be 103 bytes long.
    public var socket: URL { .temporaryDirectory.appending(path: tag.map { "steno-test-\($0).sock" } ?? "steno-control.sock") }
    /// Tells test copies apart where names are shared by all apps.
    public var tag: String? {
        testFolder.map { folder in
            String(folder.standardizedFileURL.path.utf8.reduce(14_695_981_039_346_656_037 as UInt64) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36)
        }
    }

    /// Makes the folders of a test copy. macOS has the user's.
    public func prepare() throws {
        guard isTestCopy else { return }
        for folder in [support, temporary, movies, music, downloads] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }
}
