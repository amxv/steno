import Foundation
import OSLog
import StenoCore

/// Collects one dictation for `DeveloperCapture`. A draft exists only while the
/// hidden developer default is on, from a successful transcription until reset.
struct DeveloperCaptureDraft {
    let id = UUID().uuidString
    let createdAt = Date()
    let audio: RecordedAudio
    let transcription: TranscriptionSettings
    let reply: TranscriptionReply
    let corrected: String
    let cleanup: CleanupSettings
    let vocabularyTerms: Int
    var cleaned: CleanupResult?
    var delivered: String?

    /// Moves the recordings into the archive and writes the record off the main actor.
    func save(timing: DictationTiming?, target: CleanupTarget, log: Logger) {
        let record = DeveloperCapture.Record(
            id: id, createdAt: createdAt, appVersion: stenoVersion, recordingSeconds: audio.duration,
            silenceTrimmedSeconds: audio.trimmedSeconds, uploadBytes: timing?.uploadBytes ?? 0, targetApp: target.name,
            formattingStyle: target.style, transcription: transcription, answeredBy: reply.model,
            fallbackReason: reply.fallbackStart, transcriptionSeconds: timing?.transcriptionSeconds ?? 0,
            rawTranscript: reply.text, dictionaryCorrected: corrected, vocabularyTerms: vocabularyTerms,
            cleanup: cleanup, cleanupOutcome: timing?.cleanup ?? "unknown", cleanupSkippedReason: cleaned?.skippedReason,
            cleanupSeconds: timing?.cleanupSeconds ?? 0, cleaned: cleaned?.text, delivered: delivered,
            delivery: timing?.delivery ?? "unknown")
        let audio = audio
        Task.detached(priority: .utility) {
            do {
                let file = try DeveloperCapture().save(record, audio: audio.file, original: audio.originalFile)
                log.info("Developer capture saved \(file.lastPathComponent, privacy: .public)")
            } catch {
                log.error("Developer capture failed: \(error.localizedDescription, privacy: .public)")
                try? FileManager.default.removeItem(at: audio.file)
                if let original = audio.originalFile { try? FileManager.default.removeItem(at: original) }
            }
        }
    }
}
