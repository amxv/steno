import Foundation

public struct RecordingCommand: Codable, Sendable {
    public enum Action: String, Codable, Sendable {
        case start, status, stop, cancel, press
        /// From the version an update installed, to the one it replaced.
        case takeOver
    }
    /// What a test copy takes in place of the shortcuts and buttons, which stay with the user's steno.
    public enum Key: String, Codable, CaseIterable, Sendable {
        case dictation, audio, screen, microphone, download, discard, cancel, recover, retry, state, quit
    }
    public let action: Action
    public let id: UUID?
    public let seconds: Int?
    public let key: Key?

    public init?(action: Action, id: UUID? = nil, seconds: Int? = nil, key: Key? = nil) {
        guard (action == .press) == (key != nil) else { return nil }
        if let seconds, action != .start || !(1...1199).contains(seconds) { return nil }
        self.action = action
        self.id = id
        self.seconds = seconds
        self.key = key
    }
}

public struct RecordingReply: Codable, Sendable {
    public let state: String
    public var id: UUID?
    public var systemAudio: Bool?
    public var durationSeconds: Double?
    public var audioPath: String?
    public var error: String?

    public init(state: String, id: UUID? = nil, systemAudio: Bool? = nil, durationSeconds: Double? = nil,
                audioPath: String? = nil, error: String? = nil) {
        self.state = state
        self.id = id
        self.systemAudio = systemAudio
        self.durationSeconds = durationSeconds
        self.audioPath = audioPath
        self.error = error
    }

    public static func failure(_ message: String) -> Self { .init(state: "failed", error: message) }
}

/// Owns only CLI sessions. Manual recordings never acquire a command ID.
@MainActor public final class RecordingControl {
    public typealias Reply = @MainActor @Sendable (RecordingReply) -> Void
    public private(set) var id: UUID?
    public var active: Bool { id != nil }
    private var last: RecordingReply?
    private var startReply: Reply?
    private var waiters: [Reply] = []
    private var seconds: Int?
    private var timer: Task<Void, Never>?
    private var systemAudio = false
    private var started: ContinuousClock.Instant?

    public init() {}

    private func snapshot(_ state: String) -> RecordingReply {
        let elapsed = started.map { start -> Double in
            let parts = start.duration(to: .now).components
            return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        }
        return .init(state: state, id: id, systemAudio: systemAudio, durationSeconds: elapsed)
    }

    public func handle(_ command: RecordingCommand, session: DictationSession, includeSystemAudio: Bool,
                       toggle: () -> Void, cancel: () -> Void, reply: @escaping Reply) {
        guard command.action != .press, command.action != .takeOver, RecordingCommand(action: command.action, id: command.id, seconds: command.seconds) != nil
        else { return reply(.failure("Invalid recording request.")) }
        if command.action == .start {
            guard !active, session.state == .idle, session.recordingForRetry == nil else {
                return reply(.failure("steno is busy or has a recording waiting for Retry."))
            }
            id = UUID()
            systemAudio = includeSystemAudio
            seconds = command.seconds
            if seconds == nil { startReply = reply } else { waiters.append(reply) }
            toggle()
            return
        }
        if let requested = command.id, requested != id {
            if command.action == .status, requested == last?.id, let last { return reply(last) }
            return reply(.failure("That CLI recording is not active."))
        }
        if command.action == .status {
            return reply(active ? snapshot(session.state.rawValue) :
                .init(state: session.state == .idle ? "idle" : "busy"))
        }
        guard active else { return reply(.failure("No active CLI recording.")) }
        if command.action == .cancel {
            let result = snapshot("cancelled")
            finish(result)
            cancel()
            reply(result)
        } else {
            guard session.state == .recording else { return reply(.failure("Recording is \(session.state.rawValue).")) }
            waiters.append(reply)
            toggle()
        }
    }

    public func didStart(stop: @escaping @MainActor () -> Void) {
        guard let id else { return }
        started = .now
        var result = snapshot("recording")
        result.durationSeconds = 0
        startReply?(result)
        startReply = nil
        if let seconds {
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                if self?.id == id { stop() }
            }
        }
    }

    public func saved(_ file: URL, duration: Double) {
        var result = snapshot("saved")
        result.audioPath = file.path
        result.durationSeconds = duration
        finish(result)
    }

    public func failed(_ message: String) {
        guard active else { return }
        var result = snapshot("failed")
        result.error = message
        finish(result)
    }

    private func finish(_ result: RecordingReply) {
        timer?.cancel()
        timer = nil
        last = result
        id = nil
        started = nil
        let replies = waiters + [startReply].compactMap { $0 }
        waiters = []
        startReply = nil
        for reply in replies { reply(result) }
    }
}
