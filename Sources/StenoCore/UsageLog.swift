import Foundation

/// One billed provider request. Holds no transcript text.
public struct UsageRecord: Codable, Sendable, Equatable {
    public enum Task: String, Codable, Sendable { case speech, cleanup }

    public var date: Date
    public var task: Task
    public var providerID: String
    public var providerKind: ProviderKind
    public var model: String
    /// Speech: seconds of audio uploaded, and words in the transcript that came back.
    public var audioSeconds: Double?
    public var words: Int?
    /// Cleanup: tokens the provider reported.
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// The cost the provider reported for this request, when it reports one.
    public var reportedCost: Double?
    /// Anthropic fast mode, billed at a premium.
    public var fast: Bool?
    /// Anthropic prompt cache tokens, billed apart from `inputTokens`.
    public var cacheWriteTokens: Int?
    public var cacheReadTokens: Int?

    public init(date: Date = .now, task: Task, providerID: String, providerKind: ProviderKind, model: String,
                audioSeconds: Double? = nil, words: Int? = nil, inputTokens: Int? = nil, outputTokens: Int? = nil,
                reportedCost: Double? = nil, fast: Bool? = nil, cacheWriteTokens: Int? = nil, cacheReadTokens: Int? = nil) {
        self.date = date
        self.task = task
        self.providerID = providerID
        self.providerKind = providerKind
        self.model = model
        self.audioSeconds = audioSeconds
        self.words = words
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.reportedCost = reportedCost
        self.fast = fast
        self.cacheWriteTokens = cacheWriteTokens
        self.cacheReadTokens = cacheReadTokens
    }
}

/// Usage a cleanup reply reported, passed out of `CleanupClient`.
public struct CleanupUsage: Sendable, Equatable {
    public let inputTokens: Int
    public let outputTokens: Int
    public let reportedCost: Double?
    public let fast: Bool
    public let cacheWriteTokens: Int
    public let cacheReadTokens: Int

    public init(inputTokens: Int, outputTokens: Int, reportedCost: Double?, fast: Bool,
                cacheWriteTokens: Int = 0, cacheReadTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.reportedCost = reportedCost
        self.fast = fast
        self.cacheWriteTokens = cacheWriteTokens
        self.cacheReadTokens = cacheReadTokens
    }
}

/// An append-only JSON Lines file of `UsageRecord`s, kept for `retention`.
public actor UsageLog {
    public static let retention: TimeInterval = 60 * 24 * 60 * 60
    public nonisolated let file: URL

    public init(file: URL) { self.file = file }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public func append(_ record: UsageRecord) throws {
        var line = try Self.encoder.encode(record)
        line.append(0x0A)
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    /// Every readable record within `retention`, oldest first. Rewrites the file
    /// without expired lines when there are any.
    public func load(now: Date = .now) throws -> [UsageRecord] {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return [] }
        let cutoff = now.addingTimeInterval(-Self.retention)
        var expired = false
        let records = data.split(separator: 0x0A).compactMap { line -> UsageRecord? in
            guard let record = try? Self.decoder.decode(UsageRecord.self, from: Data(line)) else { return nil }
            if record.date < cutoff { expired = true; return nil }
            return record
        }.sorted { $0.date < $1.date }
        if expired {
            let lines = try records.map { try Self.encoder.encode($0) + Data([0x0A]) }
            try lines.reduce(Data(), +).write(to: file, options: .atomic)
        }
        return records
    }
}
