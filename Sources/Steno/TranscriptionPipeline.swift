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
    let usage: UsageRecorder?
    let connection: @MainActor @Sendable (String) async throws -> ProviderConnection

    static func testClip() throws -> URL {
        guard let url = Bundle.main.url(forResource: "transcription-test", withExtension: "m4a") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The bundled test recording is missing."])
        }
        return url
    }

    /// Sends `audio`, `seconds` long, and logs the billed seconds once the model answers.
    nonisolated func request(_ model: TranscriptionModel, audio: Data, seconds: Double) async throws -> String {
        let endpoint = try await connection(model.providerID)
        try Task.checkCancellation()
        let text = try await TranscriptionClient(session: endpoint.session).transcribe(audio: audio, provider: endpoint.provider,
            apiKey: endpoint.key, model: model.model, language: settings.transcription.language)
        if let usage {
            let provider = endpoint.provider
            await MainActor.run { usage.recordSpeech(model: model, provider: provider, seconds: seconds, transcript: text) }
        }
        return text
    }

    func transcribe(file: URL, probe: ProbeOutcome) async throws -> TimedTranscript {
        let start = ContinuousClock.now
        let audio = try Data(contentsOf: file, options: .mappedIfSafe)
        let seconds = UsageRecorder.seconds(of: file)
        let transcriber = Transcriber { model, data in try await request(model, audio: data, seconds: seconds) }
        let reply = try await transcriber.transcribe(audio, settings: settings.transcription, probe: probe)
        return TimedTranscript(reply: reply, seconds: start.duration(to: .now).secondsValue)
    }

    func probe() async throws {
        let clip = try Self.testClip()
        _ = try await request(settings.transcription.primary, audio: try Data(contentsOf: clip), seconds: UsageRecorder.seconds(of: clip))
    }

    /// Opens the cleanup connection while the user speaks, with a free request.
    func warmCleanup() async {
        let config = settings.cleanup
        guard config.enabled, config.providerID != settings.transcription.providerID,
              let endpoint = try? await connection(config.providerID) else { return }
        guard !Task.isCancelled else { return }
        let request = CleanupClient.modelsRequest(provider: endpoint.provider, apiKey: endpoint.key)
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
