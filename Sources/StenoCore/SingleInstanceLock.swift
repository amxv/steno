import Darwin
import Foundation

/// The descriptor owns the lock. Keep the file in place so all contenders lock the same inode.
public final class SingleInstanceLock {
    public enum Failure: Error, Equatable {
        case alreadyRunning
        case system(Int32)
    }

    private let descriptor: Int32

    /// Waits up to `seconds` for a steno that is quitting.
    public init(at url: URL = Places.current.lock, waiting seconds: Double = 0) throws {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Failure.system(errno) }
        let deadline = ContinuousClock.now + .seconds(seconds)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EWOULDBLOCK || code == EINTR, ContinuousClock.now < deadline {
                usleep(5_000)
                continue
            }
            close(descriptor)
            throw code == EWOULDBLOCK ? Failure.alreadyRunning : Failure.system(code)
        }
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }
}
