import Darwin
import Foundation

/// How `steno record` reaches the running app: one JSON command line in, one JSON reply
/// line out, over a Unix socket in the user's private temporary folder.
public enum RecordingSocket {
    public static var defaultPath: URL { URL.temporaryDirectory.appending(path: "steno-control.sock") }

    public enum Failure: LocalizedError, Equatable {
        case notRunning, noReply, pathTooLong, system(Int32)
        public var errorDescription: String? {
            switch self {
            case .notRunning: "steno isn't running. Open steno, then try again."
            case .noReply: "steno closed the connection without replying. It may have quit."
            case .pathTooLong: "The control socket path is too long."
            case .system(let code): "Control socket error: \(String(cString: strerror(code)))"
            }
        }
    }

    /// Sends `command` to the app and waits for its reply, which for a stop or a timed
    /// recording comes once the file is saved.
    public static func send(_ command: RecordingCommand, path: URL = defaultPath) throws -> RecordingReply {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.system(errno) }
        defer { close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = try address(path)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            let code = errno
            throw code == ENOENT || code == ECONNREFUSED ? Failure.notRunning : Failure.system(code)
        }
        try writeAll(fd, try JSONEncoder().encode(command) + Data("\n".utf8))
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while !received.contains(UInt8(ascii: "\n")) {
            let count = read(fd, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            received.append(contentsOf: chunk[..<count])
        }
        guard let line = received.split(separator: UInt8(ascii: "\n")).first, !line.isEmpty else { throw Failure.noReply }
        return try JSONDecoder().decode(RecordingReply.self, from: Data(line))
    }

    static func address(_ path: URL) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw Failure.system(errno) }
                offset += count
            }
        }
    }
}

/// The app's end of `RecordingSocket`. Only processes of the same user may connect.
@MainActor public final class RecordingServer {
    public typealias Handler = @MainActor (RecordingCommand, @escaping RecordingControl.Reply) -> Void
    private let path: URL
    private let source: DispatchSourceRead
    private let handler: Handler
    private var connections: Set<Connection> = []

    public init(path: URL = RecordingSocket.defaultPath, handler: @escaping Handler) throws {
        self.path = path
        self.handler = handler
        var address = try RecordingSocket.address(path)
        // The single-instance lock makes any socket left here a dead one.
        unlink(path.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RecordingSocket.Failure.system(errno) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path.path, 0o600) == 0, listen(fd, 8) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else {
            let code = errno
            close(fd)
            throw RecordingSocket.Failure.system(code)
        }
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.acceptAll(fd) }
        }
        source.resume()
    }

    public func stop() {
        source.cancel()
        unlink(path.path)
        for connection in connections { connection.close() }
        connections = []
    }

    private func acceptAll(_ listener: Int32) {
        while true {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            var uid: uid_t = 0, gid: gid_t = 0
            var one: Int32 = 1
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(),
                  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
                Darwin.close(fd)
                continue
            }
            let connection = Connection(fd: fd)
            connections.insert(connection)
            connection.onLine = { [weak self, weak connection] line in
                guard let self, let connection else { return }
                guard let command = try? JSONDecoder().decode(RecordingCommand.self, from: line) else {
                    return finish(connection, .failure("steno could not read that request. Update the steno command."))
                }
                handler(command) { [weak self, weak connection] reply in
                    guard let self, let connection else { return }
                    finish(connection, reply)
                }
            }
            connection.onClose = { [weak self, weak connection] in
                if let connection { self?.connections.remove(connection) }
            }
            connection.start()
        }
    }

    private func finish(_ connection: Connection, _ reply: RecordingReply) {
        if let data = try? JSONEncoder().encode(reply) {
            // A reply is far smaller than the socket buffer, so this never waits.
            try? RecordingSocket.writeAll(connection.fd, data + Data("\n".utf8))
        }
        connection.close()
        connections.remove(connection)
    }
}

/// Reads one request line, at most 64 KB.
@MainActor private final class Connection: Hashable {
    let fd: Int32
    var onLine: ((Data) -> Void)?
    var onClose: (() -> Void)?
    private var source: DispatchSourceRead?
    private var buffer = Data()
    private var reading = true

    init(fd: Int32) { self.fd = fd }

    nonisolated static func == (a: Connection, b: Connection) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        let fd = fd
        source.setCancelHandler { Darwin.close(fd) }
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.readAvailable() } }
        self.source = source
        source.resume()
    }

    private func readAvailable() {
        guard reading else { return }
        var chunk = [UInt8](repeating: 0, count: 4096)
        let count = read(fd, &chunk, chunk.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0, buffer.count + count <= 65_536 else { return close() }
        buffer.append(contentsOf: chunk[..<count])
        guard let end = buffer.firstIndex(of: UInt8(ascii: "\n")) else { return }
        // Stop reading; a client that hangs up while it waits doesn't cancel its recording.
        reading = false
        source?.suspend()
        onLine?(buffer[..<end])
    }

    func close() {
        guard let source else { return }
        self.source = nil
        if !reading { source.resume() }
        source.cancel()
        onClose?()
    }
}
