import Foundation

public struct RecordedAudio: Equatable, Sendable {
    public let file: URL
    public let duration: TimeInterval
    public init(file: URL, duration: TimeInterval) {
        self.file = file
        self.duration = duration
    }
}

public struct DictationSession {
    public enum State: String, Sendable {
        case idle, preparing, recording, stopping, transcribing, delivering
    }
    public enum Event {
        case toggle, ready, cancel, limitReached, deviceChanged
        case recordingFinished(RecordedAudio)
        case transcribed(String), delivered(pastePosted: Bool), failure(String)
    }
    public enum Effect: Equatable {
        case prepare, startRecording, stopRecording, reset, pulse
        case transcribe(RecordedAudio), deliver(String), toast(String), error(String)
    }
    public private(set) var state = State.idle
    public init() {}

    public mutating func handle(_ event: Event) -> [Effect] {
        switch (state, event) {
        case (.idle, .toggle):
            state = .preparing
            return [.prepare]
        case (.preparing, .ready):
            state = .recording
            return [.startRecording]
        case (.recording, .toggle), (.recording, .limitReached), (.recording, .deviceChanged):
            state = .stopping
            return [.stopRecording]
        case (.stopping, .recordingFinished(let audio)):
            guard audio.duration >= 0.3 else { state = .idle; return [.reset] }
            state = .transcribing
            return [.transcribe(audio)]
        case (.transcribing, .transcribed(let text)):
            guard !text.isEmpty else { state = .idle; return [.reset, .toast("Didn't catch that")] }
            state = .delivering
            return [.deliver(text)]
        case (.delivering, .delivered(let pastePosted)):
            state = .idle
            return pastePosted ? [.reset] : [.reset, .toast("Copied to clipboard")]
        case (.transcribing, .toggle), (.delivering, .toggle), (.stopping, .toggle):
            return [.pulse]
        case (.idle, _):
            return []
        case (_, .cancel), (.preparing, .toggle):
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
