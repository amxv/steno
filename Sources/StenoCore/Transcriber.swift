import Foundation

public enum ProbeOutcome: Sendable {
    case answered
    case pending(Duration)
    case failed(any Error)

    fileprivate var hedgeImmediately: Bool {
        switch self {
        case .answered: false
        case .pending(let elapsed): elapsed >= .seconds(2)
        case .failed: true
        }
    }
}

public struct TranscriptionReply: Sendable {
    public let text: String
    public let model: TranscriptionModel
    public let fallbackStart: String?
}

public struct Transcriber: Sendable {
    public typealias Request = @Sendable (TranscriptionModel, Data) async throws -> String
    private let request: Request
    private let timeout: Duration

    public init(timeout: Duration = .seconds(45), request: @escaping Request) {
        self.timeout = timeout
        self.request = request
    }

    private enum Event: Sendable {
        case reply(primary: Bool, Result<String, any Error>)
        case hedge, timeout
    }

    public func transcribe(_ audio: Data, settings: TranscriptionSettings,
                           probe: ProbeOutcome) async throws -> TranscriptionReply {
        try Task.checkCancellation()
        if case .failed(let error) = probe, case .unauthorized = error as? ProviderError { throw error }
        let primary = settings.primary
        let fallback = settings.fallback
        let delay = Duration.seconds(max(0, min(settings.hedgeDelaySeconds, 86400)))
        @Sendable func send(_ model: TranscriptionModel, primary: Bool) async -> Event {
            do {
                try Task.checkCancellation()
                return .reply(primary: primary, .success(try await request(model, audio)))
            } catch { return .reply(primary: primary, .failure(error)) }
        }
        return try await withThrowingTaskGroup(of: Event.self) { group in
            defer { group.cancelAll() }
            var fallbackStart: String?
            var primaryError: (any Error)?
            var fallbackFailed = false
            group.addTask { await send(primary, primary: true) }
            group.addTask { try await Task.sleep(for: timeout); return .timeout }
            if let fallback {
                if probe.hedgeImmediately {
                    fallbackStart = "together with primary (probe)"
                    group.addTask { await send(fallback, primary: false) }
                } else {
                    group.addTask { try await Task.sleep(for: delay); return .hedge }
                }
            }
            while let event = try await group.next() {
                try Task.checkCancellation()
                switch event {
                case .timeout: throw ProviderError.timeout
                case .reply(let isPrimary, .success(let text)):
                    return TranscriptionReply(text: text, model: isPrimary ? primary : (fallback ?? primary),
                                              fallbackStart: fallbackStart)
                case .reply(true, .failure(let error)):
                    if case .unauthorized = error as? ProviderError { throw error }
                    guard fallback != nil, !fallbackFailed else { throw error }
                    primaryError = error
                case .reply(false, .failure):
                    if let primaryError { throw primaryError }
                    fallbackFailed = true
                    continue
                case .hedge: break
                }
                if let fallback, fallbackStart == nil {
                    fallbackStart = primaryError == nil ? "after hedge delay" : "on primary failure"
                    group.addTask { await send(fallback, primary: false) }
                }
            }
            throw CancellationError()
        }
    }
}
