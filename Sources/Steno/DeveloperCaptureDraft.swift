import Foundation
import OSLog
import StenoCore

/// Collects one dictation for `DeveloperCapture`. A draft exists only while the
/// hidden developer default is on, from the end of transcription until reset,
/// including a failed transcription.
struct DeveloperCaptureDraft {
    let id = UUID().uuidString
    let createdAt = Date()
    let audio: RecordedAudio
    let transcription: TranscriptionSettings
    /// Nil when transcription failed.
    let reply: TranscriptionReply?
    var transcriptionError: String?
    let corrected: String
    /// The saved cleanup settings, replaced by what actually ran once cleanup answers.
    var cleanup: CleanupSettings
    let vocabulary: [String]
    var cleaned: CleanupResult?
    var cleanupError: String?
    var delivered: String?
    /// The screen context cleanup received. The record keeps its terms and the
    /// screenshot's size, never the screenshot.
    var screen: ScreenContext?

    init(audio: RecordedAudio, transcription: TranscriptionSettings, reply: TranscriptionReply, corrected: String,
         cleanup: CleanupSettings, vocabulary: [String]) {
        self.audio = audio
        self.transcription = transcription
        self.reply = reply
        self.corrected = corrected
        self.cleanup = cleanup
        self.vocabulary = Array(vocabulary.prefix(500))
    }

    /// A transcription failure. Its audio stays in place for Retry, so `save` copies it.
    init(audio: RecordedAudio, transcription: TranscriptionSettings, error: String, cleanup: CleanupSettings) {
        self.audio = audio
        self.transcription = transcription
        reply = nil
        transcriptionError = error
        corrected = ""
        self.cleanup = cleanup
        vocabulary = []
    }

    /// Moves the recordings into the archive and writes the record off the main actor.
    func save(timing: DictationTiming?, target: CleanupTarget, log: Logger) {
        let record = DeveloperCapture.Record(
            id: id, createdAt: createdAt, appVersion: stenoVersion, recordingSeconds: audio.duration,
            silenceTrimmedSeconds: audio.trimmedSeconds, uploadBytes: timing?.uploadBytes ?? 0, targetApp: target.name,
            formattingStyle: target.style, transcription: transcription, answeredBy: reply?.model,
            fallbackReason: reply?.fallbackStart, transcriptionSeconds: timing?.transcriptionSeconds ?? 0,
            rawTranscript: reply?.text ?? "", dictionaryCorrected: corrected, vocabularyTerms: vocabulary.count,
            cleanup: cleanup, cleanupOutcome: reply == nil ? "not_reached" : timing?.cleanup ?? "unknown",
            cleanupSkippedReason: cleaned?.skippedReason, cleanupSeconds: timing?.cleanupSeconds ?? 0,
            cleaned: cleaned?.text, delivered: delivered, delivery: timing?.delivery ?? "unknown",
            transcriptionError: transcriptionError, vocabulary: vocabulary,
            cleanupRejectedOutput: cleaned?.rejectedOutput, cleanupError: cleanupError,
            screenTerms: screen?.terms, screenshotWidth: screen?.image == nil ? nil : screen?.imageWidth,
            screenshotHeight: screen?.image == nil ? nil : screen?.imageHeight, screenshotBytes: screen?.image?.count)
        let audio = audio
        let copy = reply == nil
        Task.detached(priority: .utility) {
            do {
                let file = try DeveloperCapture().save(record, audio: audio.file, original: audio.originalFile, copy: copy)
                log.info("Developer capture saved \(file.lastPathComponent, privacy: .public)")
            } catch {
                log.error("Developer capture failed: \(error.localizedDescription, privacy: .public)")
                guard !copy else { return }
                try? FileManager.default.removeItem(at: audio.file)
                if let original = audio.originalFile { try? FileManager.default.removeItem(at: original) }
            }
        }
    }

    /// Deletes captures past the retention window, off the main actor.
    nonisolated static func pruneArchive() {
        Task.detached(priority: .utility) { try? DeveloperCapture().prune() }
    }
}
