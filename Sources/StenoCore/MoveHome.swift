import Foundation

/// The move of an earlier install to `~/Applications`: up to 0.6.0 steno lived in `/Applications`, and
/// before 0.3 in `~/.local/bin`.
///
/// `install.sh --move` does the work, because an update has to do it with steno closed too. This knows when
/// the app has to ask for it: when it was opened at an old place, or when it was moved while something still
/// needed the old place, which then holds a link.
public struct MoveHome: Sendable {
    public struct Result: Sendable {
        /// steno is at its new place.
        public let moved: Bool
        /// What the user should know, or nil.
        public let problem: String?
    }

    public let app: URL
    private let old: [URL]
    private let bundle: URL
    private let bundleID: String
    private let environment: [String: String]

    /// Nil for a test copy, unless a test names a folder that stands in for `/Applications`.
    public init?(places: Places = .current, bundle: URL = Bundle.main.bundleURL, bundleID: String? = Bundle.main.bundleIdentifier,
                 environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let bundleID else { return nil }
        let home: URL, applications: String
        if let app = places.installedApp {
            home = app.deletingLastPathComponent().deletingLastPathComponent()
            applications = "/Applications"
        } else {
            guard let folder = environment["STENO_APPLICATIONS_DIR"], let testHome = environment["HOME"],
                  Self.resolved(URL(filePath: testHome)) != Self.resolved(.homeDirectory) else { return nil }
            home = URL(filePath: testHome, directoryHint: .isDirectory)
            applications = folder
        }
        app = home.appending(path: "Applications/steno.app", directoryHint: .isDirectory)
        old = [URL(filePath: applications, directoryHint: .isDirectory).appending(path: "steno.app", directoryHint: .isDirectory),
               home.appending(path: ".local/bin/steno.app", directoryHint: .isDirectory)]
        self.bundle = bundle
        self.bundleID = bundleID
        self.environment = environment.merging(["HOME": home.path, "STENO_APPLICATIONS_DIR": applications, "STENO_BUNDLE_ID": bundleID]) { $1 }
    }

    public var oldFolders: [URL] { old.map { $0.deletingLastPathComponent() } }

    /// Also true when `~/Applications` is a link to `/Applications`, where there is nothing to move.
    public var isHome: Bool { Self.resolved(bundle) == Self.resolved(app) }

    /// True for a copy that has to hand over to the one in `~/Applications`.
    public var isAtOldPlace: Bool { !isHome && old.contains { Self.resolved($0) == Self.resolved(bundle) } }

    /// True while an old place still holds a copy, or the link that stands in for it.
    public var isUnfinished: Bool {
        old.contains { place in
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: place.path) {
                return ([app] + old).contains { $0.path == target }
            }
            guard Self.resolved(place) != Self.resolved(app),
                  let data = try? Data(contentsOf: place.appending(path: "Contents/Info.plist")),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return false }
            return info["CFBundleIdentifier"] as? String == bundleID
        }
    }

    /// Takes a moment, and up to a few seconds while an update is running.
    public func run() -> Result {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [bundle.appending(path: "Contents/Resources/install.sh").path, "--move"]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        do { try process.run() } catch { return Result(moved: false, problem: error.localizedDescription) }
        let said = String(decoding: (try? errors.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
        process.waitUntilExit()
        // An update holds the lock. It moves steno, or the next start does.
        if process.terminationStatus == 75 { return Result(moved: false, problem: nil) }
        let notes = said.split(separator: "\n").filter { $0.hasPrefix("steno: ") }.map { String($0.dropFirst(7)) }
        let moved = process.terminationStatus == 0 && FileManager.default.isExecutableFile(atPath: app.appending(path: "Contents/MacOS/steno").path)
        let problem = notes.isEmpty ? nil : notes.joined(separator: "\n")
        return Result(moved: moved, problem: problem ?? (moved ? nil : "steno could not move to \(app.path)."))
    }

    private static func resolved(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
}
