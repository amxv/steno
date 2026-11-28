import Foundation

/// Runs `body` while holding an exclusive `flock` on `<file>.lock`, a lock the app
/// and the command line share, so a read-modify-write of `file` never loses a
/// change the other process saved in between.
func withExclusiveLock<T>(on file: URL, _ body: () throws -> T) throws -> T {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let lock = open(file.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
    guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { close(lock) }
    while flock(lock, LOCK_EX) != 0 {
        guard errno == EINTR else { throw CocoaError(.fileWriteUnknown) }
    }
    return try body()
}
