import Foundation

/// Calls `onChange` on `queue` whenever an entry in `folder` is added, removed or
/// renamed, which includes every atomic save of a file in it.
public final class FolderWatcher: @unchecked Sendable {
    private let source: DispatchSourceFileSystemObject

    public init?(folder: URL, queue: DispatchQueue = .main, onChange: @escaping @Sendable () -> Void) {
        let descriptor = open(folder.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: queue)
        source.setEventHandler(handler: onChange)
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    public func stop() { source.cancel() }

    deinit { source.cancel() }
}
