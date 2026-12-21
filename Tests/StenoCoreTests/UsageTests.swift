import Foundation
import Testing
@testable import StenoCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func speech(_ hoursAgo: Double, seconds: Double = 60, model: String = "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B") -> UsageRecord {
    UsageRecord(date: now.addingTimeInterval(-hoursAgo * 3600), task: .speech, providerID: "deepinfra", providerKind: .openAI,
                model: model, audioSeconds: seconds)
}

private func cleanup(_ hoursAgo: Double, cost: Double) -> UsageRecord {
    UsageRecord(date: now.addingTimeInterval(-hoursAgo * 3600), task: .cleanup, providerID: "deepinfra", providerKind: .openAI,
                model: "nvidia/NVIDIA-Nemotron-3.5-Lightning", inputTokens: 2000, outputTokens: 50, reportedCost: cost)
}

private var prices: PriceBook {
    var book = PriceBook()
    book.providers["deepinfra"] = ["nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B": .init(perAudioSecond: 0.002 / 60)]
    return book
}

@Test func priceBookReadsDeepInfraModelsAndPricesEachTask() throws {
    let json = #"{"data":[{"id":"stt","metadata":{"pricing":{"input_seconds":7.5e-06}}},{"id":"llm","metadata":{"pricing":{"input_tokens":0.06,"output_tokens":0.16}}},{"id":"none","metadata":{}}]}"#
    let parsed = PriceBook.parseModels(Data(json.utf8))
    #expect(parsed == ["stt": .init(perAudioSecond: 7.5e-06), "llm": .init(inputPerMillion: 0.06, outputPerMillion: 0.16)])
    #expect(PriceBook.parseModels(Data("nope".utf8)).isEmpty)
    #expect(abs((prices.cost(speech(1)) ?? 0) - 0.002) < 1e-12)
    #expect(prices.cost(cleanup(1, cost: 0.0003)) == 0.0003)
    #expect(prices.cost(speech(1, model: "unknown")) == nil)
    let opus = UsageRecord(task: .cleanup, providerID: "anthropic", providerKind: .anthropic, model: "claude-opus-5-5",
                           inputTokens: 1_000_000, outputTokens: 1_000_000, cacheWriteTokens: 1_000_000, cacheReadTokens: 1_000_000)
    // $4 input + $20 output + $5 cache write (1.25x) + $0.20 cache read.
    #expect(abs((PriceBook().cost(opus) ?? 0) - 29.2) < 1e-9)
    // Opus 5.6 costs the same; usage from before it replaced standard Opus 5.5 keeps its price.
    var newer = opus
    newer.model = "claude-opus-5-6"
    #expect(abs((PriceBook().cost(newer) ?? 0) - 29.2) < 1e-9)
    // Both Sonnets: $2 input + $10 output + $2.50 cache write + $0.10 cache read.
    for model in ["claude-sonnet-5-5", "claude-sonnet-5-6"] {
        var sonnet = opus
        sonnet.model = model
        #expect(abs((PriceBook().cost(sonnet) ?? 0) - 14.6) < 1e-9)
    }
    var fast = opus
    fast.fast = true
    #expect(abs((PriceBook().cost(fast) ?? 0) - 58.4) < 1e-9)
}

@Test func forecastScalesTheObservedWindowToAMonth() {
    // Six hours of use: the projection rests on those six hours.
    let records = [speech(6), speech(3), cleanup(2, cost: 0.001)]
    let forecast = CostForecast(records: records, prices: prices, now: now, calendar: Calendar(identifier: .gregorian))
    #expect(forecast.basis == "the last 6 hours")
    let speechLine = forecast.lines.first { $0.bucket == .deepInfraSpeech }
    #expect(speechLine?.requests == 2 && abs((speechLine?.spent ?? 0) - 0.004) < 1e-12)
    #expect(abs((speechLine?.monthly ?? 0) - 0.004 / 6 * 720) < 1e-9)
    #expect(forecast.lines.map(\.bucket) == [.deepInfraSpeech, .deepInfraCleanup, .anthropicCleanup])
    #expect(forecast.days.count == 14)
    // Older history is capped at the last seven days.
    let long = CostForecast(records: [speech(24 * 20), speech(1)], prices: prices, now: now)
    #expect(long.basis == "the last 7 days" && long.lines[0].requests == 1)
    // A single fresh request still gives an hour-long window, not a huge spike.
    let fresh = CostForecast(records: [speech(0.01)], prices: prices, now: now)
    #expect(fresh.window == CostForecast.minWindow && fresh.basis == "the last hour")
    #expect(CostForecast(records: [], prices: prices, now: now).basis == nil)
    let unpriced = CostForecast(records: [speech(1, model: "unknown")], prices: prices, now: now)
    #expect(unpriced.lines[0].unpriced == 1 && unpriced.lines[0].spent == 0)
}

@Test func usageLogAppendsAndDropsExpiredLines() async throws {
    let root = URL.temporaryDirectory.appending(path: "steno-usage-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let log = UsageLog(file: root.appending(path: "usage.jsonl"))
    #expect(try await log.load().isEmpty)
    let old = speech(24 * 61)
    try await log.append(old)
    try await log.append(speech(2))
    try await log.append(cleanup(1, cost: 0.01))
    try Data("garbage\n".utf8).write(to: root.appending(path: "other"))
    let loaded = try await log.load(now: now)
    #expect(loaded.count == 2 && loaded.first?.task == .speech)
    let text = try String(contentsOf: log.file, encoding: .utf8)
    #expect(text.split(separator: "\n").count == 2 && !text.contains("transcript"))
}

@Test func comparisonPricesTheSameUsageOnEveryModel() throws {
    var book = PriceBook()
    book.providers["deepinfra"] = ["zai-org/GLM-5.3-Flash": .init(inputPerMillion: 0.15, outputPerMillion: 0.5),
                                   "Qwen/Qwen3-ASR-0.6B": .init(perAudioSecond: 3.33e-06)]
    // One hour of use: two speech requests and two cleanups 10 minutes apart on Sonnet.
    let records = [
        UsageRecord(date: now.addingTimeInterval(-3600), task: .speech, providerID: "deepinfra", providerKind: .openAI,
                    model: "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B", audioSeconds: 30, words: 60),
        UsageRecord(date: now.addingTimeInterval(-3000), task: .speech, providerID: "deepinfra", providerKind: .openAI,
                    model: "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B", audioSeconds: 30, words: 40),
        UsageRecord(date: now.addingTimeInterval(-3600), task: .cleanup, providerID: "anthropic", providerKind: .anthropic,
                    model: "claude-sonnet-5-6", inputTokens: 300, outputTokens: 100, cacheWriteTokens: 2000),
        UsageRecord(date: now.addingTimeInterval(-3000), task: .cleanup, providerID: "anthropic", providerKind: .anthropic,
                    model: "claude-sonnet-5-6", inputTokens: 300, outputTokens: 100, cacheWriteTokens: 2000)
    ]
    let sonnet = try #require(ModelCatalog.cleanup(id: "claude-sonnet-5-6")).applied(to: CleanupSettings())
    let comparison = try #require(ModelComparison(records: records, prices: book, transcription: TranscriptionSettings().primary,
                                                  cleanup: sonnet, now: now))
    let profile = comparison.profile
    #expect(profile.speechRequests == 2 && profile.audioSeconds == 60 && profile.words == 100)
    #expect(profile.cleanupRequests == 2 && profile.inputTokens == 4600 && profile.outputTokens == 200)
    #expect(profile.cacheSessions == 2 && profile.cachedPrefixTokens == 2000)
    let month = CostForecast.month / 3600
    func monthly(_ list: [ModelComparison.Estimate], _ id: String) -> Double? { list.first { $0.id == id }?.monthly ?? nil }
    // Nemotron Transcribe uses DeepInfra's published $0.002 a minute.
    #expect(abs((monthly(comparison.speech, TranscriptionSettings.defaultModel) ?? 0) - 0.002 * month) < 1e-9)
    #expect(comparison.speech.first { $0.current }?.id == TranscriptionSettings.defaultModel)
    // The current model's estimate matches what was actually spent.
    let spent = records.filter { $0.task == .cleanup }.compactMap { PriceBook().cost($0) }.reduce(0, +)
    #expect(abs((monthly(comparison.cleanup, "claude-sonnet-5-6") ?? 0) - spent * month) < 1e-9)
    // At Opus 5.6's rates: 600 input at $4, 4,000 cache write at $5 and 200 output at $20 per
    // million is $0.0264. Fast mode doubles it; GLM uses its token prices on the same tokens.
    let opus = 0.0264 * month
    #expect(abs((monthly(comparison.cleanup, "claude-opus-5-6") ?? 0) - opus) < 1e-9)
    #expect(abs((monthly(comparison.cleanup, "claude-opus-5-5-fast") ?? 0) - opus * 2) < 1e-9)
    #expect(!comparison.cleanup.contains { ["claude-opus-5-5", "claude-sonnet-5-5"].contains($0.id) })
    #expect(abs((monthly(comparison.cleanup, "glm-5.3-flash") ?? 0) - (4600 * 0.15 + 200 * 0.5) / 1e6 * month) < 1e-12)
    // Unpriced models sort last, cheapest first otherwise.
    let prices = comparison.cleanup.map(\.monthly)
    let known = prices.compactMap(\.self)
    #expect(known == known.sorted() && prices.suffix(prices.count - known.count).allSatisfy { $0 == nil })
    #expect(ModelComparison(records: [], prices: book, transcription: TranscriptionSettings().primary, cleanup: sonnet) == nil)
}

@Test func comparisonCountsCacheSessionsFromGapsWithoutAnthropicData() throws {
    let times = [0.0, 60, 120, 900, 960]
    let records = times.map {
        UsageRecord(date: now.addingTimeInterval(-3600 + $0), task: .cleanup, providerID: "deepinfra", providerKind: .openAI,
                    model: "zai-org/GLM-5.3-Flash", inputTokens: 2300, outputTokens: 100)
    }
    let comparison = try #require(ModelComparison(records: records, prices: PriceBook(), transcription: TranscriptionSettings().primary,
                                                  cleanup: CleanupSettings(), now: now))
    #expect(comparison.profile.cacheSessions == 2 && comparison.profile.cachedPrefixTokens == ModelComparison.defaultPrefixTokens)
}
