import Foundation

public struct RecordedAudio: Equatable, Sendable {
    public let file: URL
    /// Captured time, including any silence trimmed from `file`.
    public let duration: TimeInterval
    /// Seconds of long pauses left out of `file`.
    public let trimmedSeconds: TimeInterval
    /// The untrimmed recording, written only for developer capture.
    public let originalFile: URL?
    public init(file: URL, duration: TimeInterval, trimmedSeconds: TimeInterval = 0, originalFile: URL? = nil) {
        self.file = file
        self.duration = duration
        self.trimmedSeconds = trimmedSeconds
        self.originalFile = originalFile
    }
}

public struct DictationSession {
    public enum State: String, Sendable {
        case idle, preparing, recording, stopping, saving, transcribing, cleaning, delivering
    }
    public enum Event {
        /// `copied` is nil when the path went to the `steno record` command instead of the clipboard.
        case toggle, toggleAudio, saved(copied: Bool?), ready, cancel, retry, limitReached, deviceChanged
        case recordingFinished(RecordedAudio)
        case transcribed(String, cleanupEnabled: Bool), cleaned(String, skipped: Bool)
        case delivered(pastePosted: Bool, audio: DictationClipboard.Result? = nil), failure(String)
    }
    public enum Effect: Equatable {
        case prepare, startRecording, stopRecording, reset, pulse
        case save(RecordedAudio), transcribe(RecordedAudio), clean(String), deliver(String), toast(String), error(String)
    }
    public private(set) var state = State.idle
    public private(set) var recordingForRetry: RecordedAudio?
    public private(set) var audioOnly = false
    private var retrySave = false
    private var cleanupSkipped = false
    public init() {}

    public mutating func handle(_ event: Event) -> [Effect] {
        switch (state, event) {
        case (.idle, .toggle), (.idle, .toggleAudio):
            if case .toggleAudio = event { audioOnly = true } else { audioOnly = false }
            cleanupSkipped = false
            state = .preparing
            return [.prepare]
        case (.preparing, .ready):
            recordingForRetry = nil
            retrySave = false
            state = .recording
            return [.startRecording]
        case (.idle, .retry):
            guard let audio = recordingForRetry else { return [] }
            audioOnly = retrySave
            if retrySave { state = .saving; return [.save(audio)] }
            cleanupSkipped = false
            state = .transcribing
            return [.transcribe(audio)]
        case (.recording, .toggleAudio):
            audioOnly = true
            state = .stopping
            return [.stopRecording]
        case (.recording, .toggle), (.recording, .limitReached), (.recording, .deviceChanged):
            state = .stopping
            return [.stopRecording]
        case (.stopping, .recordingFinished(let audio)):
            guard audio.duration >= 0.3 else { state = .idle; return [.reset] }
            recordingForRetry = audio
            retrySave = audioOnly
            if audioOnly { state = .saving; return [.save(audio)] }
            state = .transcribing
            return [.transcribe(audio)]
        case (.saving, .saved(let copied)):
            recordingForRetry = nil
            state = .idle
            switch copied {
            case nil: return [.reset, .toast("Audio saved")]
            case true?: return [.reset, .toast("Audio path copied")]
            case false?: return [.reset, .error("Saved in ~/Music/steno. Could not copy the path.")]
            }
        case (.transcribing, .transcribed(let text, let cleanupEnabled)):
            recordingForRetry = nil
            guard !text.isEmpty else { state = .idle; return [.reset, .toast("Didn't catch that")] }
            if cleanupEnabled {
                state = .cleaning
                return [.clean(text)]
            }
            state = .delivering
            return [.deliver(text)]
        case (.cleaning, .cleaned(let text, let skipped)):
            cleanupSkipped = skipped
            state = .delivering
            return [.deliver(text)]
        case (.delivering, .delivered(let pastePosted, let audio)):
            state = .idle
            if let audio {
                let note = cleanupSkipped ? " Cleanup skipped." : ""
                switch audio {
                case .copied:
                    let message = pastePosted ? "Audio path copied." : "Audio path copied. Transcript in Recent."
                    return [.reset, .toast(message + note)]
                case .changed:
                    return [.reset, .toast("Audio saved. Kept your newer clipboard." + note)]
                case .unread:
                    return [.reset, .error("Paste unconfirmed. Audio saved in ~/Music/steno. Transcript in Recent." + note)]
                case .writeFailed:
                    return [.reset, .error("Clipboard unavailable. Audio saved in ~/Music/steno. Transcript in Recent." + note)]
                case .saveFailed:
                    return [.reset, .error("Could not save audio. Transcript in Recent." + note)]
                }
            }
            if cleanupSkipped {
                return [.reset, .toast(pastePosted ? "Cleanup skipped" : "Copied to clipboard. Cleanup skipped.")]
            }
            return pastePosted ? [.reset] : [.reset, .toast("Copied to clipboard")]
        case (.saving, .toggle), (.transcribing, .toggle), (.cleaning, .toggle), (.delivering, .toggle), (.stopping, .toggle):
            return [.pulse]
        case (.idle, _):
            return []
        case (_, .cancel), (.preparing, .toggle), (.preparing, .toggleAudio):
            if state != .preparing { recordingForRetry = nil }
            state = .idle
            return [.reset]
        case (_, .failure(let message)):
            state = .idle
            return [.reset, .error(message)]
        default:
            return []
        }
    }
}
