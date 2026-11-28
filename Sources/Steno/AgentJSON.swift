import Foundation
import StenoCore

/// A capture record with absolute paths to its files, as one flat JSON object.
struct CaptureJSON: Encodable {
    let capture: DeveloperCapture.Stored
    init(_ capture: DeveloperCapture.Stored) { self.capture = capture }

    private enum Keys: String, CodingKey { case recordPath, audioPath, originalAudioPath }

    func encode(to encoder: Encoder) throws {
        try capture.record.encode(to: encoder)
        var fields = encoder.container(keyedBy: Keys.self)
        try fields.encode(capture.recordFile.path, forKey: .recordPath)
        try fields.encode(capture.audio.path, forKey: .audioPath)
        try fields.encode(capture.originalAudio?.path, forKey: .originalAudioPath)
    }
}

struct EntryJSON: Encodable {
    let term: String
    let soundsLike: [String]
    init(_ entry: DictionaryEntry) { (term, soundsLike) = (entry.term, entry.soundsLike) }
}

/// The stored results of a capture next to the current dictionary and cleanup on its raw transcript.
struct RerunJSON: Encodable {
    struct Previous: Encodable {
        let dictionaryCorrected: String
        let cleaned: String?
        let delivered: String?
        let cleanupModel: String
        let cleanupOutcome: String
        init(_ record: DeveloperCapture.Record) {
            dictionaryCorrected = record.dictionaryCorrected
            cleaned = record.cleaned
            delivered = record.delivered
            cleanupModel = record.cleanupModel
            cleanupOutcome = record.cleanupOutcome
        }
    }

    struct Current: Encodable {
        let dictionaryCorrected: String
        let cleaned: String
        let outcome: String
        let skippedReason: String?
        let rejectedOutput: String?
        let cleanupSeconds: Double
        let cleanupModel: String
        let cleanupProviderID: String
        let vocabulary: [String]
        let targetApp: String
        let formattingStyle: FormattingStyle
    }

    let id: String
    let rawTranscript: String
    let previous: Previous
    let current: Current
}

struct ModelsJSON: Encodable {
    struct Transcription: Encodable { let name, model, providerID: String }
    struct Cleanup: Encodable {
        let id, name, providerID, model: String
        let extraBody: [String: JSONValue]
        let timeoutSeconds: Double
    }
    let savedTranscriptionModel: String
    let savedCleanupModel: String
    let currentCleanup: String?
    let transcription: [Transcription]
    let cleanup: [Cleanup]

    init(saved: AppSettings, currentCleanup: String?) {
        savedTranscriptionModel = saved.transcription.model
        savedCleanupModel = saved.cleanup.model
        self.currentCleanup = currentCleanup
        transcription = ModelCatalog.transcription.map { .init(name: $0.name, model: $0.model, providerID: $0.providerID) }
        cleanup = ModelCatalog.cleanup.map {
            .init(id: $0.id, name: $0.name, providerID: $0.provider.id, model: $0.model, extraBody: $0.extraBody,
                  timeoutSeconds: $0.timeoutSeconds)
        }
    }
}

/// A key for every provider, from `STENO_PROVIDER_KEY`, so command-line tests leave the Keychain alone.
struct FixedSecretStore: SecretStore {
    let key: String
    func key(for providerID: String) async throws -> String? { key }
    func setKey(_ key: String?, for providerID: String) async throws {}
}

struct ScreenContextJSON: Encodable {
    let app: String
    let seconds: Double
    let terms: [String]
    let screenshotWidth: Int?
    let screenshotHeight: Int?
    let screenshotBytes: Int?
}

struct InstructionsJSON: Encodable {
    let instructions: String
    let rules: [String]
    let characters: Int
    let limit: Int
}
