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
        case toggle, toggleAudio, saved(copied: Bool?), ready, cancel, retry, recover(RecordedAudio), limitReached, deviceChanged
        case recordingFinished(RecordedAudio)
        case transcribed(String, cleanupEnabled: Bool), cleaned(String, skipped: Bool)
        /// `blocked` when steno wasn't allowed to paste, not when there was nothing to paste into.
        case delivered(pastePosted: Bool, blocked: Reminder? = nil), failure(String, SystemPage? = nil)
    }
    public enum Effect: Equatable {
        /// `keepCancelled` comes before the `reset` that would delete the recording.
        case prepare, startRecording, stopRecording, keepCancelled, reset, pulse
        case save(RecordedAudio), transcribe(RecordedAudio), clean(String), deliver(String), copy(String), toast(String), error(String, SystemPage? = nil)
    }
    /// Seconds. Anything shorter is a slip of the finger.
    public static let shortest = 0.3
    public private(set) var state = State.idle
    public private(set) var recordingForRetry: RecordedAudio?
    public private(set) var audioOnly = false
    private var retrySave = false
    /// A recovered dictation only goes to the clipboard, also after a Retry. The user has moved on from
    /// the field it was meant for.
    private var onlyCopies = false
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
            onlyCopies = false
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
            guard audio.duration >= Self.shortest else { state = .idle; return [.reset] }
            recordingForRetry = audio
            retrySave = audioOnly
            if audioOnly { state = .saving; return [.save(audio)] }
            state = .transcribing
            return [.transcribe(audio)]
        case (.idle, .recover(let audio)):
            // One recording waits for Retry at a time, and this must not push it out.
            guard recordingForRetry == nil else { return [] }
            recordingForRetry = audio
            retrySave = false
            audioOnly = false
            cleanupSkipped = false
            onlyCopies = true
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
            return [onlyCopies ? .copy(text) : .deliver(text)]
        case (.cleaning, .cleaned(let text, let skipped)):
            cleanupSkipped = skipped
            state = .delivering
            return [onlyCopies ? .copy(text) : .deliver(text)]
        case (.delivering, .delivered(let pastePosted, let blocked)):
            state = .idle
            let skipped = cleanupSkipped ? " Cleanup skipped." : ""
            switch blocked {
            case .full?:
                let problem = Problem("Copied to clipboard and in Recent. steno isn't allowed to paste it.\(skipped)", missing: .accessibility)
                return [.reset, .error(problem.text, problem.page)]
            case .brief?: return [.reset, .toast("Copied to clipboard, Accessibility is off\(skipped.isEmpty ? "" : ".\(skipped)")")]
            case nil: break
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
            let recorded = state != .preparing
            if recorded { recordingForRetry = nil }
            state = .idle
            return recorded && !audioOnly ? [.keepCancelled, .reset] : [.reset]
        case (_, .failure(let message, let page)):
            state = .idle
            return [.reset, .error(message, page)]
        default:
            return []
        }
    }
}
