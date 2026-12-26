import Darwin
import Foundation

/// The files a process was started from.
///
/// macOS checks who asks for the microphone, the screen or Accessibility by looking up the file the process
/// runs. Once that file is deleted the lookup fails, and a recording holds nothing but silence, without an
/// error. Moving the file is fine. So an update keeps a bundle that something still runs from.
public enum RunningFiles {
    /// Where the bundle of a running steno goes when an update replaces it, beside the new one.
    static let replacedPrefix = ".steno-replaced-"
    /// Where installers work. One that was cut short leaves it behind.
    private static let stagePrefix = ".steno-release."

    /// Where macOS finds the file of a process, wherever it was moved. Nil once it is deleted.
    public static func path(of process: pid_t = getpid()) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(process, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// Without links, as `path(of:)` gives it.
    static func real(_ url: URL) -> String? {
        guard let real = realpath(url.path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    public static func areUsed(in folder: URL) -> Bool {
        guard let prefix = real(folder).map({ $0 + "/" }) else { return false }
        // Room for processes that start in between.
        var processes = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 200)
        let count = Int(proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.size)))
        return processes.prefix(max(count, 0)).contains { path(of: $0)?.hasPrefix(prefix) == true }
    }

    /// Swaps the two bundles in one step, so even an interrupted update leaves a complete one installed. The
    /// installer then deletes `staged`, so a replaced bundle that is in use moves out of its way. Installers of
    /// earlier releases call this in the release they install, and get the same.
    public static func exchange(_ staged: URL, with installed: URL) throws {
        try swap(staged, installed)
        // A link takes the place of a bundle that moves.
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: staged.path)) == nil, areUsed(in: staged) else { return }
        let kept = installed.deletingLastPathComponent().appending(path: "\(replacedPrefix)\(UUID().uuidString.prefix(8)).app")
        guard rename(staged.path, kept.path) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            try swap(staged, installed)
            throw error
        }
    }

    private static func swap(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Deletes the replaced bundles nothing runs from any more. Only an installer, which holds the install
    /// lock, may pass its own `stage` and have those of others removed too.
    public static func removeUnused(in folders: [URL], stage: URL? = nil) {
        let fm = FileManager.default
        for folder in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                guard name.hasPrefix(replacedPrefix) || (stage != nil && name.hasPrefix(stagePrefix) && name != stage?.lastPathComponent)
                else { continue }
                let item = folder.appending(path: name)
                guard (try? fm.attributesOfItem(atPath: item.path)[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                      !areUsed(in: item) else { continue }
                try? fm.removeItem(at: item)
            }
        }
    }
}

/// The bundle this steno was opened from.
public struct OwnBundle: Sendable {
    public let url: URL
    private let bundleID: String?
    /// The file this process started from, which tells it from another at the same path.
    private let started: UInt64?

    /// Create it when the process starts.
    public init(url: URL = Bundle.main.bundleURL, bundleID: String? = Bundle.main.bundleIdentifier) {
        self.url = url
        self.bundleID = bundleID
        started = Self.file(url)
    }

    private static func file(_ bundle: URL) -> UInt64? {
        try? FileManager.default.attributesOfItem(atPath: bundle.appending(path: "Contents/MacOS/steno").path)[.systemFileNumber] as? UInt64
    }

    /// True when another steno is there now, and this one runs from files that were kept or deleted.
    public func isReplaced(running: String? = RunningFiles.path()) -> Bool {
        guard let installed = RunningFiles.real(url.appending(path: "Contents/MacOS/steno")),
              installed != running || Self.file(url) != started, let bundleID,
              let data = try? Data(contentsOf: url.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        return info["CFBundleIdentifier"] as? String == bundleID
    }
}
