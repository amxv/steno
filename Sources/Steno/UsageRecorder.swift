import AVFoundation
import Foundation
import StenoCore

/// Logs every billed request to `usage.jsonl` and keeps the Usage tab's forecast.
/// Records stay on this Mac and hold no transcript text.
final class UsageRecorder: ObservableObject {
    private let log: UsageLog
    private let pricesFile: URL
    @Published private(set) var forecast: CostForecast?
    /// Every record within retention and the prices, for model comparisons.
    @Published private(set) var records: [UsageRecord] = []
    @Published private(set) var prices = PriceBook()
    /// Fetches a provider's `GET /models` reply, for its published prices.
    var fetchModels: (@MainActor (String) async throws -> Data)?

    init(folder: URL) {
        log = UsageLog(file: folder.appending(path: "usage.jsonl"))
        pricesFile = folder.appending(path: "prices.json")
        if let saved = try? JSONDecoder().decode(PriceBook.self, from: Data(contentsOf: pricesFile)) { prices = saved }
    }

    func record(_ record: UsageRecord) {
        let log = log
        Task.detached(priority: .utility) { try? await log.append(record) }
    }

    func recordSpeech(model: TranscriptionModel, provider: Provider, seconds: Double, transcript: String) {
        record(UsageRecord(task: .speech, providerID: provider.id, providerKind: provider.kind, model: model.model,
                           audioSeconds: seconds, words: transcript.split(whereSeparator: \.isWhitespace).count))
    }

    func recordCleanup(_ usage: CleanupUsage, model: String, provider: Provider) {
        record(UsageRecord(task: .cleanup, providerID: provider.id, providerKind: provider.kind, model: model,
                           inputTokens: usage.inputTokens, outputTokens: usage.outputTokens,
                           reportedCost: usage.reportedCost, fast: usage.fast ? true : nil,
                           cacheWriteTokens: usage.cacheWriteTokens > 0 ? usage.cacheWriteTokens : nil,
                           cacheReadTokens: usage.cacheReadTokens > 0 ? usage.cacheReadTokens : nil))
    }

    /// Reloads the log and, at most daily, the prices of providers that publish them.
    func refresh(providers: [Provider]) async {
        for provider in providers where provider.kind == .openAI {
            let fetched = prices.fetchedAt[provider.id] ?? .distantPast
            guard Date.now.timeIntervalSince(fetched) > 86_400, let fetchModels,
                  let data = try? await fetchModels(provider.id) else { continue }
            let parsed = PriceBook.parseModels(data)
            guard !parsed.isEmpty else { continue }
            prices.providers[provider.id] = parsed
            prices.fetchedAt[provider.id] = .now
            if let encoded = try? JSONEncoder().encode(prices) { try? encoded.write(to: pricesFile, options: .atomic) }
        }
        records = (try? await log.load()) ?? []
        forecast = CostForecast(records: records, prices: prices)
    }

    /// Seconds of audio in a recording, for speech pricing.
    nonisolated static func seconds(of file: URL) -> Double {
        guard let audio = try? AVAudioFile(forReading: file), audio.processingFormat.sampleRate > 0 else { return 0 }
        return Double(audio.length) / audio.processingFormat.sampleRate
    }
}
