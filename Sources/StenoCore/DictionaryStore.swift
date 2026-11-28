import Foundation

public struct DictionaryEntry: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var term: String
    public var soundsLike: [String]

    public init(id: UUID = UUID(), term: String = "", soundsLike: [String] = []) {
        self.id = id
        self.term = term
        self.soundsLike = soundsLike
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        term = try fields.decodeIfPresent(String.self, forKey: .term) ?? ""
        soundsLike = try fields.decodeIfPresent([String].self, forKey: .soundsLike) ?? []
    }
}

public struct DictionaryStore: Sendable {
    public let file: URL
    public init(file: URL = URL.applicationSupportDirectory.appending(path: "steno/dictionary.json")) {
        self.file = file
    }

    private struct Document: Codable {
        var schemaVersion = 1
        var entries: [DictionaryEntry]

        init(entries: [DictionaryEntry]) { self.entries = entries }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let version = try fields.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            guard version <= 1 else { throw DictionaryError.newerSchema(version) }
            entries = try fields.decodeIfPresent([DictionaryEntry].self, forKey: .entries) ?? []
        }
    }

    public enum DictionaryError: LocalizedError {
        case newerSchema(Int)
        public var errorDescription: String? {
            switch self {
            case .newerSchema(let version): "Dictionary schema \(version) requires a newer version of steno."
            }
        }
    }

    public func load() throws -> [DictionaryEntry] {
        do { return try JSONDecoder().decode(Document.self, from: Data(contentsOf: file)).entries }
        catch CocoaError.fileReadNoSuchFile { return [] }
    }

    /// Reads the saved entries, applies `transform` and saves the result while holding
    /// an exclusive lock, so the app and the command line never overwrite each other.
    /// Returns the entries as saved.
    @discardableResult
    public func update(_ transform: (inout [DictionaryEntry]) throws -> Void) throws -> [DictionaryEntry] {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lock = open(file.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            guard errno == EINTR else { throw CocoaError(.fileWriteUnknown) }
        }
        var entries = try load()
        try transform(&entries)
        try save(entries)
        return entries
    }

    public func save(_ entries: [DictionaryEntry]) throws {
        _ = try load() // A document upgraded since launch must also remain untouched.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Document(entries: entries))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
