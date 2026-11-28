import Foundation
import OSLog
import StenoCore

struct DictationTiming {
    var recordingSeconds = 0.0
    var trimmedSeconds = 0.0
    var uploadBytes = 0
    var transcriptionStart: ContinuousClock.Instant?
    var transcriptionSeconds = 0.0
    var model = "none"
    var cleanupStart: ContinuousClock.Instant?
    var cleanupSeconds = 0.0
    var cleanup = "not_reached"
    var delivery = "cancelled"

    mutating func measure(_ audio: RecordedAudio) {
        recordingSeconds = audio.duration
        trimmedSeconds = audio.trimmedSeconds
        uploadBytes = (try? audio.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    func write(to log: Logger) {
        let elapsed = transcriptionStart?.duration(to: .now).secondsValue ?? transcriptionSeconds
        let cleanElapsed = cleanupStart?.duration(to: .now).secondsValue ?? cleanupSeconds
        log.info("dictation duration_s=\(recordingSeconds, privacy: .public) trimmed_s=\(trimmedSeconds, privacy: .public) bytes=\(uploadBytes, privacy: .public) transcription_s=\(elapsed, privacy: .public) model=\(model, privacy: .public) cleanup_s=\(cleanElapsed, privacy: .public) cleanup=\(cleanup, privacy: .public) delivery=\(delivery, privacy: .public)")
    }
}
