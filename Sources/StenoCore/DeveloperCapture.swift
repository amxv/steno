import Foundation

/// Maintainer-only archive of dictation audio and pipeline results for accuracy,
/// cleanup and latency work. It has no Settings UI and is off by default. Turn it
/// on with `defaults write com.amxv.steno DeveloperSaveDictationAudio -bool true`.
/// The archive stays on this Mac. steno never uploads it.
public struct DeveloperCapture: Sendable {
    public static let defaultsKey = "DeveloperSaveDictationAudio"
    public static let defaultDirectory = URL.applicationSupportDirectory
        .appending(path: "steno/developer-recordings", directoryHint: .isDirectory)

    public let directory: URL
    public init(directory: URL = Self.defaultDirectory) { self.directory = directory }

    public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    /// One dictation's results. Text fields hold exactly what each stage produced.
    public struct Record: Codable, Sendable, Equatable {
        public var id: String
        public var createdAt: Date
        public var appVersion: String
        /// Set by `save`: the uploaded audio, with long pauses trimmed.
        public var audioFile = ""
        /// Set by `save`: the untrimmed recording, when one was written.
        public var originalAudioFile: String?
        public var recordingSeconds: Double
        public var silenceTrimmedSeconds: Double
        public var uploadBytes: Int
        public var targetApp: String
        public var formattingStyle: FormattingStyle
        public var transcriptionPrimary: TranscriptionModel
        public var transcriptionFallback: TranscriptionModel?
        public var transcriptionLanguage: String
        public var transcriptionAnsweredBy: TranscriptionModel
        public var transcriptionFallbackReason: String?
        public var transcriptionSeconds: Double
        public var rawTranscript: String
        public var dictionaryCorrected: String
        public var vocabularyTerms: Int
        public var cleanupEnabled: Bool
        public var cleanupProviderID: String
        public var cleanupModel: String
        public var cleanupOutcome: String
        public var cleanupSkippedReason: String?
        public var cleanupSeconds: Double
        public var cleaned: String?
        public var delivered: String?
        public var delivery: String

        public init(id: String, createdAt: Date, appVersion: String, recordingSeconds: Double, silenceTrimmedSeconds: Double,
                    uploadBytes: Int, targetApp: String, formattingStyle: FormattingStyle,
                    transcription: TranscriptionSettings, answeredBy: TranscriptionModel, fallbackReason: String?,
                    transcriptionSeconds: Double, rawTranscript: String, dictionaryCorrected: String, vocabularyTerms: Int,
                    cleanup: CleanupSettings, cleanupOutcome: String, cleanupSkippedReason: String?, cleanupSeconds: Double,
                    cleaned: String?, delivered: String?, delivery: String) {
            self.id = id
            self.createdAt = createdAt
            self.appVersion = appVersion
            self.recordingSeconds = recordingSeconds
            self.silenceTrimmedSeconds = silenceTrimmedSeconds
            self.uploadBytes = uploadBytes
            self.targetApp = targetApp
            self.formattingStyle = formattingStyle
            transcriptionPrimary = transcription.primary
            transcriptionFallback = transcription.fallback
            transcriptionLanguage = transcription.language
            transcriptionAnsweredBy = answeredBy
            transcriptionFallbackReason = fallbackReason
            self.transcriptionSeconds = transcriptionSeconds
            self.rawTranscript = rawTranscript
            self.dictionaryCorrected = dictionaryCorrected
            self.vocabularyTerms = vocabularyTerms
            cleanupEnabled = cleanup.enabled
            cleanupProviderID = cleanup.providerID
            cleanupModel = cleanup.model
            self.cleanupOutcome = cleanupOutcome
            self.cleanupSkippedReason = cleanupSkippedReason
            self.cleanupSeconds = cleanupSeconds
            self.cleaned = cleaned
            self.delivered = delivered
            self.delivery = delivery
        }
    }

    /// Moves the recordings into the archive and writes `<stem>.json` beside them.
    /// On the same volume the moves are renames, so no audio is copied or re-encoded.
    @discardableResult
    public func save(_ record: Record, audio: URL, original: URL?) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let stem = Self.stem(id: record.id, date: record.createdAt)
        var record = record
        record.audioFile = "\(stem).\(audio.pathExtension)"
        try fm.moveItem(at: audio, to: directory.appending(path: record.audioFile))
        if let original, fm.fileExists(atPath: original.path) {
            let name = "\(stem)-original.\(original.pathExtension)"
            try fm.moveItem(at: original, to: directory.appending(path: name))
            record.originalAudioFile = name
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let file = directory.appending(path: "\(stem).json")
        try encoder.encode(record).write(to: file, options: .atomic)
        return file
    }

    /// Sortable, filesystem-safe names such as `20261128-092859-<id>`, in local time.
    static func stem(id: String, date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let parts = [c.month, c.day, c.hour, c.minute, c.second].map { String(format: "%02d", $0 ?? 0) }
        return "\(c.year ?? 0)\(parts[0])\(parts[1])-\(parts[2])\(parts[3])\(parts[4])-\(id)"
    }
}
