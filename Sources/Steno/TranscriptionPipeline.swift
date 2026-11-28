import Foundation
import StenoCore

struct TimedTranscript {
    let reply: TranscriptionReply
    let seconds: Double
}

struct ProviderConnection: Sendable {
    let provider: Provider
    let key: String
    let session: URLSession
}

extension Duration {
    var secondsValue: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

struct TranscriptionPipeline {
    let settings: AppSettings
    let connection: @MainActor @Sendable (String) async throws -> ProviderConnection

    static func testClip() throws -> URL {
        guard let url = Bundle.main.url(forResource: "transcription-test", withExtension: "m4a") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The bundled test recording is missing."])
        }
        return url
    }

    nonisolated func request(_ model: TranscriptionModel, audio: Data) async throws -> String {
        let endpoint = try await connection(model.providerID)
        try Task.checkCancellation()
        return try await TranscriptionClient(session: endpoint.session).transcribe(audio: audio, provider: endpoint.provider,
            apiKey: endpoint.key, model: model.model, language: settings.transcription.language)
    }

    func transcribe(file: URL, probe: ProbeOutcome) async throws -> TimedTranscript {
        let start = ContinuousClock.now
        let audio = try Data(contentsOf: file, options: .mappedIfSafe)
        let transcriber = Transcriber(request: request)
        let reply = try await transcriber.transcribe(audio, settings: settings.transcription, probe: probe)
        return TimedTranscript(reply: reply, seconds: start.duration(to: .now).secondsValue)
    }

    func probe() async throws {
        let audio = try Data(contentsOf: Self.testClip())
        _ = try await request(settings.transcription.primary, audio: audio)
    }

    func warmCleanup() async {
        let id = settings.cleanup.providerID
        guard settings.cleanup.enabled, id != settings.transcription.providerID,
              let endpoint = try? await connection(id) else { return }
        guard !Task.isCancelled else { return }
        var request = URLRequest(url: endpoint.provider.baseURL.appending(path: "models"))
        request.setValue("Bearer \(endpoint.key)", forHTTPHeaderField: "Authorization")
        _ = try? await endpoint.session.data(for: request)
    }
}

/// Recording owns the probe's lifetime. Taking a snapshot at stop never awaits the network.
final class RecordingProbe {
    private var task: Task<Void, Never>?
    private var warmup: Task<Void, Never>?
    private var start = ContinuousClock.now
    private var result: ProbeOutcome?
    var outcome: ProbeOutcome { result ?? .pending(start.duration(to: .now)) }

    func begin(_ pipeline: TranscriptionPipeline, unauthorized: @escaping () -> Void) {
        cancel()
        let previous = task
        result = nil
        start = .now
        task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            start = .now
            do {
                try await pipeline.probe()
                guard !Task.isCancelled else { return }
                result = .answered
            } catch {
                guard !Task.isCancelled else { return }
                result = .failed(error)
                if case .unauthorized = error as? ProviderError { unauthorized() }
            }
        }
        warmup = Task { await pipeline.warmCleanup() }
    }

    func cancel() {
        task?.cancel()
        warmup?.cancel()
    }
}
