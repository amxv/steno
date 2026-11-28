import Foundation

public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let text: String
    public let rawText: String
    public let appName: String
    public let durationSeconds: Double

    public init(id: UUID = UUID(), createdAt: Date = .now, text: String, rawText: String,
                appName: String, durationSeconds: Double) {
        self.id = id
        // The on-disk ISO 8601 format has whole-second precision.
        self.createdAt = Date(timeIntervalSince1970: floor(createdAt.timeIntervalSince1970))
        self.text = text
        self.rawText = rawText
        self.appName = appName
        self.durationSeconds = durationSeconds
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        text = try fields.decodeIfPresent(String.self, forKey: .text) ?? ""
        rawText = try fields.decodeIfPresent(String.self, forKey: .rawText) ?? text
        id = try fields.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        createdAt = try fields.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        appName = try fields.decodeIfPresent(String.self, forKey: .appName) ?? ""
        durationSeconds = try fields.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
    }

    public var preview: String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count <= 60 ? line : String(line.prefix(59)) + "…"
    }
}

public struct HistoryStore: Sendable {
    public let file: URL

    public init(file: URL = URL.applicationSupportDirectory.appending(path: "steno/history.json")) {
        self.file = file
    }

    public enum HistoryError: LocalizedError {
        case newerSchema(Int)
        public var errorDescription: String? {
            switch self {
            case .newerSchema(let version): "History schema \(version) requires a newer version of steno."
            }
        }
    }

    private struct Document: Codable {
        var schemaVersion = 1
        let entries: [HistoryEntry]

        init(_ entries: [HistoryEntry]) {
            self.entries = Array(entries.sorted { $0.createdAt > $1.createdAt }.prefix(50))
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let version = try fields.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            guard version <= 1 else { throw HistoryError.newerSchema(version) }
            self.init(try fields.decodeIfPresent([HistoryEntry].self, forKey: .entries) ?? [])
        }
    }

    public func load() throws -> [HistoryEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(Document.self, from: Data(contentsOf: file)).entries }
        catch CocoaError.fileReadNoSuchFile { return [] }
    }

    @discardableResult public func append(_ entry: HistoryEntry) throws -> [HistoryEntry] {
        let document = try Document([entry] + load())
        try write(document)
        return document.entries
    }

    public func clear() throws {
        _ = try load() // Preserve a newer or unreadable document.
        try write(Document([]))
    }

    private func write(_ document: Document) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(document)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
