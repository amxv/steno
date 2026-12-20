import AVFAudio

public enum AudioExport {
    public static let folder = URL.musicDirectory.appending(path: "steno", directoryHint: .isDirectory)
    /// Saving keeps only this many recordings in the folder, the newest.
    public static let kept = 10

    @concurrent public static func save(_ recording: RecordedAudio, in directory: URL = folder) async throws -> URL {
        let source = recording.file
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...50 * 1024 * 1024).contains(size) else { throw Failure.invalidSize }
        let file = try AVAudioFile(forReading: source)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        guard seconds > 0, seconds <= 1200 else { throw Failure.invalidDuration }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let stamp = Date.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let destination = directory.appending(path: "steno-\(stamp)-\(UUID().uuidString.prefix(8)).m4a")
        let staging = directory.appending(path: ".\(UUID()).tmp")
        defer { try? fm.removeItem(at: staging) }
        try Task.checkCancellation()
        try fm.copyItem(at: source, to: staging)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: destination)
        prune(directory)
        return destination
    }

    /// Deletes all but the newest `kept` recordings. Names start with a sortable UTC time.
    public static func prune(_ directory: URL = folder, keeping count: Int = kept) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        let recordings = names.filter { $0.hasPrefix("steno-") && $0.hasSuffix(".m4a") }.sorted(by: >)
        for name in recordings.dropFirst(count) { try? fm.removeItem(at: directory.appending(path: name)) }
    }

    private enum Failure: LocalizedError {
        case invalidSize, invalidDuration
        var errorDescription: String? {
            switch self {
            case .invalidSize: "The recording is empty or exceeds 50 MiB."
            case .invalidDuration: "The recording is empty or exceeds 20 minutes."
            }
        }
    }
}
