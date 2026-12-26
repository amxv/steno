import Darwin
import Foundation

/// Where one running copy of steno keeps the dictations it is working on. The copy holds a lock on its
/// folder for as long as it runs, and macOS releases it however the copy ends. So a folder without a
/// lock is what a crash left behind, and a folder with one belongs to someone.
public final class RecordingFolder {
    public let url: URL
    private let lock: Int32

    /// Deletes what copies that are gone left in `temporary`, and makes a new folder.
    public init(in temporary: URL = Places.current.temporary) throws {
        let fm = FileManager.default
        let all = temporary.appending(path: "steno-dictations", directoryHint: .isDirectory)
        try fm.createDirectory(at: all, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Copies take turns here, so that none sees another's folder before it is locked.
        let turn = open(all.appending(path: ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard turn >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(turn) }
        while flock(turn, LOCK_EX) != 0 {
            guard errno == EINTR else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
        for name in try fm.contentsOfDirectory(atPath: all.path) where name != ".lock" {
            let folder = all.appending(path: name, directoryHint: .isDirectory)
            guard let lock = Self.lock(folder) else { continue }
            try? fm.removeItem(at: folder)
            close(lock)
        }
        url = all.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let lock = Self.lock(url) else { throw POSIXError(.EWOULDBLOCK) }
        self.lock = lock
    }

    deinit { close(lock) }

    /// Nil when another copy has it.
    private static func lock(_ folder: URL) -> Int32? {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    /// Up to 0.5.1 all copies shared one folder, and each emptied it as it started. Call this only while
    /// holding the lock of the user's steno, which such a copy would hold too.
    public static func removeSharedFolder(in temporary: URL = Places.current.temporary) {
        try? FileManager.default.removeItem(at: temporary.appending(path: "steno-recordings"))
    }
}
