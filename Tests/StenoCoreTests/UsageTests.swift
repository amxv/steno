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
