import Darwin
import Foundation

/// The descriptor owns the lock. Keep the file in place so all contenders lock the same inode.
public final class SingleInstanceLock {
    public enum Failure: Error, Equatable {
        case alreadyRunning
        case system(Int32)
    }

    private let descriptor: Int32

    public init(at url: URL = URL(filePath: "/tmp/steno-\(getuid()).lock")) throws {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Failure.system(errno) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(descriptor)
            throw code == EWOULDBLOCK ? Failure.alreadyRunning : Failure.system(code)
        }
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }
}
