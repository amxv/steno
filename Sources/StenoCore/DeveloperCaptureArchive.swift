import Foundation

/// Reads and prunes the developer capture archive. Each capture is a
/// `<date>-<time>-<id>` stem with `.json`, `.m4a` and optionally `-original.m4a`.
extension DeveloperCapture {
    /// One archived capture with absolute paths to its files.
    public struct Stored: Sendable, Equatable {
        public let record: Record
        public let recordFile: URL
        public let audio: URL
        public let originalAudio: URL?
    }

    /// Every readable capture, newest first. Unreadable records are skipped.
    public func list() throws -> [Stored] {
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        let decoder = Self.decoder
        return files.filter { $0.pathExtension == "json" && Self.captureStem($0) != nil }.compactMap { file in
            guard let record = try? decoder.decode(Record.self, from: Data(contentsOf: file)) else { return nil }
            return Stored(record: record, recordFile: directory.appending(path: file.lastPathComponent), audio: directory.appending(path: record.audioFile),
                          originalAudio: record.originalAudioFile.map { directory.appending(path: $0) })
        }.sorted { ($0.record.createdAt, $0.recordFile.lastPathComponent) > ($1.record.createdAt, $1.recordFile.lastPathComponent) }
    }

    public enum LookupError: LocalizedError, Equatable {
        case empty, notFound(String), ambiguous(String)
        public var errorDescription: String? {
            switch self {
            case .empty: "No developer captures. Turn on capture with `defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true`, then quit and reopen steno."
            case .notFound(let query): "No developer capture matches \(query)."
            case .ambiguous(let query): "More than one developer capture matches \(query). Use a longer id."
            }
        }
    }

    /// Finds `latest`, or a capture by id, id prefix or file stem (case-insensitive).
    public func find(_ query: String) throws -> Stored {
        let all = try list()
        guard let newest = all.first else { throw LookupError.empty }
        let key = query.lowercased()
        if key == "latest" { return newest }
        let matches = all.filter {
            $0.record.id.lowercased().hasPrefix(key) || $0.recordFile.deletingPathExtension().lastPathComponent.lowercased() == key
        }
        guard let match = matches.first else { throw LookupError.notFound(query) }
        guard matches.count == 1 || matches.contains(where: { $0.record.id.lowercased() == key }) else {
            throw LookupError.ambiguous(query)
        }
        return matches.first { $0.record.id.lowercased() == key } ?? match
    }

    /// Deletes every capture older than `maxAge` and all but the newest `keep`, audio and
    /// record together. A capture's age comes from its record, or from its oldest file when
    /// the record is missing or unreadable. Returns the number of files deleted.
    @discardableResult
    public func prune(maxAge: TimeInterval = Self.retention, keep: Int = Self.kept, now: Date = .now) throws -> Int {
        let fm = FileManager.default
        let files: [URL]
        do {
            files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        } catch CocoaError.fileReadNoSuchFile { return 0 }
        let groups = Dictionary(grouping: files.compactMap { file in Self.captureStem(file).map { ($0, file) } }, by: \.0)
        let cutoff = now.addingTimeInterval(-maxAge)
        let decoder = Self.decoder
        let captures = groups.values.map { members in
            let urls = members.map(\.1)
            let recorded = urls.first { $0.pathExtension == "json" }
                .flatMap { try? decoder.decode(Record.self, from: Data(contentsOf: $0)).createdAt }
            let modified = urls.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.min()
            return (urls: urls, created: recorded ?? modified ?? .distantPast)
        }.sorted { $0.created > $1.created }
        var deleted = 0
        for (index, capture) in captures.enumerated() where index >= keep || capture.created < cutoff {
            for url in capture.urls where (try? fm.removeItem(at: url)) != nil { deleted += 1 }
        }
        return deleted
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The `<date>-<time>-<id>` stem of an archive file, or nil for any other file.
    static func captureStem(_ file: URL) -> String? {
        var name = file.deletingPathExtension().lastPathComponent
        if name.hasSuffix("-original") { name.removeLast("-original".count) }
        return name.wholeMatch(of: /\d{8}-\d{6}-.+/) == nil ? nil : name
    }
}
