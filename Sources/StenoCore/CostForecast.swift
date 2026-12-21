import Foundation

/// Prices for turning `UsageRecord`s into dollars.
public struct PriceBook: Codable, Sendable, Equatable {
    public struct Price: Codable, Sendable, Equatable {
        public var perAudioSecond: Double?
        public var inputPerMillion: Double?
        public var outputPerMillion: Double?
        /// Prompt cache reads. Writes cost 1.25 times the input price.
        public var cacheReadPerMillion: Double?
        public init(perAudioSecond: Double? = nil, inputPerMillion: Double? = nil, outputPerMillion: Double? = nil,
                    cacheReadPerMillion: Double? = nil) {
            self.perAudioSecond = perAudioSecond
            self.inputPerMillion = inputPerMillion
            self.outputPerMillion = outputPerMillion
            self.cacheReadPerMillion = cacheReadPerMillion
        }
    }

    /// Prices an OpenAI-compatible provider published, by provider ID, then model.
    public var providers: [String: [String: Price]] = [:]
    public var fetchedAt: [String: Date] = [:]

    public init() {}

    /// Anthropic's published per-million-token rates. Fast mode costs twice as much.
    /// Models that left the catalog stay here, so their logged usage keeps its price.
    public static let anthropic: [String: Price] = [
        "claude-opus-5-6": .init(inputPerMillion: 4, outputPerMillion: 20, cacheReadPerMillion: 0.20),
        "claude-opus-5-5": .init(inputPerMillion: 4, outputPerMillion: 20, cacheReadPerMillion: 0.20),
        "claude-sonnet-5-6": .init(inputPerMillion: 2, outputPerMillion: 10, cacheReadPerMillion: 0.10),
        "claude-sonnet-5-5": .init(inputPerMillion: 2, outputPerMillion: 10, cacheReadPerMillion: 0.10),
        "claude-haiku-5-5": .init(inputPerMillion: 0.10, outputPerMillion: 0.50, cacheReadPerMillion: 0.01)
    ]

    /// Prices from DeepInfra's model pages for models its `GET /models` list omits.
    /// Nemotron 3.5 Transcribe: $0.002 per minute.
    public static let deepInfraPublished: [String: Price] = [
        "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B": .init(perAudioSecond: 0.002 / 60)
    ]

    /// The price for `model` on `providerID`: what the provider listed, else a published fallback.
    public func price(providerID: String, model: String) -> Price? {
        providers[providerID]?[model] ?? (providerID == Provider.deepInfra.id ? Self.deepInfraPublished[model] : nil)
    }

    /// Reads `metadata.pricing` from a DeepInfra-style `GET /models` reply:
    /// `input_seconds` in dollars per audio second, `input_tokens` and
    /// `output_tokens` in dollars per million tokens.
    public static func parseModels(_ data: Data) -> [String: Price] {
        struct Reply: Decodable {
            struct Model: Decodable {
                struct Metadata: Decodable {
                    struct Pricing: Decodable {
                        let input_seconds: Double?
                        let input_tokens: Double?
                        let output_tokens: Double?
                    }
                    let pricing: Pricing?
                }
                let id: String
                let metadata: Metadata?
            }
            let data: [Model]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return [:] }
        var prices = [String: Price]()
        for model in reply.data {
            guard let pricing = model.metadata?.pricing else { continue }
            let price = Price(perAudioSecond: pricing.input_seconds, inputPerMillion: pricing.input_tokens,
                              outputPerMillion: pricing.output_tokens)
            if price != Price() { prices[model.id] = price }
        }
        return prices
    }

    /// The record's cost in dollars, or nil when no price is known.
    public func cost(_ record: UsageRecord) -> Double? {
        if let reported = record.reportedCost { return reported }
        let price = record.providerKind == .anthropic
            ? Self.anthropic[record.model] : price(providerID: record.providerID, model: record.model)
        guard let price else { return nil }
        switch record.task {
        case .speech:
            guard let rate = price.perAudioSecond, let seconds = record.audioSeconds else { return nil }
            return rate * seconds
        case .cleanup:
            guard let input = price.inputPerMillion, let output = price.outputPerMillion else { return nil }
            let cacheRead = price.cacheReadPerMillion ?? input / 10
            let tokens = Double(record.inputTokens ?? 0) * input + Double(record.outputTokens ?? 0) * output
                + Double(record.cacheWriteTokens ?? 0) * input * 1.25 + Double(record.cacheReadTokens ?? 0) * cacheRead
            return tokens / 1_000_000 * (record.fast == true ? 2 : 1)
        }
    }
}

/// Where the Usage tab groups spending.
public enum CostBucket: String, CaseIterable, Sendable, Identifiable {
    case deepInfraSpeech, deepInfraCleanup, anthropicCleanup, other
    public var id: Self { self }

    public var title: String {
        switch self {
        case .deepInfraSpeech: "DeepInfra speech-to-text"
        case .deepInfraCleanup: "DeepInfra cleanup"
        case .anthropicCleanup: "Anthropic cleanup"
        case .other: "Other providers"
        }
    }

    public init(_ record: UsageRecord) {
        switch (record.providerKind, record.providerID, record.task) {
        case (.anthropic, _, _): self = .anthropicCleanup
        case (_, Provider.deepInfra.id, .speech): self = .deepInfraSpeech
        case (_, Provider.deepInfra.id, .cleanup): self = .deepInfraCleanup
        default: self = .other
        }
    }
}

/// A 30-day projection of recent spending, per bucket.
public struct CostForecast: Sendable {
    public struct Line: Sendable, Identifiable {
        public var id: CostBucket { bucket }
        public let bucket: CostBucket
        /// Dollars spent in the window.
        public let spent: Double
        /// `spent` scaled to 30 days.
        public let monthly: Double
        public let requests: Int
        /// Requests in the window with no known price, left out of `spent`.
        public let unpriced: Int
    }

    public struct Day: Sendable, Identifiable {
        public var id: Date { date }
        public let date: Date
        public let costs: [CostBucket: Double]
    }

    public static let month: TimeInterval = 30 * 24 * 60 * 60
    public static let maxWindow: TimeInterval = 7 * 24 * 60 * 60
    public static let minWindow: TimeInterval = 60 * 60

    public let lines: [Line]
    /// Seconds of history the projection rests on, or 0 with no usage yet.
    public let window: TimeInterval
    /// The last `chartDays` days, oldest first.
    public let days: [Day]

    public var monthlyTotal: Double { lines.reduce(0) { $0 + $1.monthly } }

    /// Uses the last 7 days, or the time since the first record when that is shorter,
    /// and at least an hour, so a short history gives a rough but usable figure.
    public init(records: [UsageRecord], prices: PriceBook, now: Date = .now, chartDays: Int = 14,
                calendar: Calendar = .current) {
        let start = max(now.addingTimeInterval(-Self.maxWindow), records.map(\.date).min() ?? now)
        let window = records.isEmpty ? 0 : max(now.timeIntervalSince(start), Self.minWindow)
        let recent = records.filter { $0.date >= start && $0.date <= now }
        lines = CostBucket.allCases.compactMap { bucket in
            let matching = recent.filter { CostBucket($0) == bucket }
            guard !matching.isEmpty || bucket != .other else { return nil }
            let costs = matching.map { prices.cost($0) }
            let spent = costs.compactMap(\.self).reduce(0, +)
            return Line(bucket: bucket, spent: spent, monthly: window > 0 ? spent / window * Self.month : 0,
                        requests: matching.count, unpriced: costs.count { $0 == nil })
        }
        self.window = window
        let today = calendar.startOfDay(for: now)
        days = (0..<chartDays).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            var costs = [CostBucket: Double]()
            for record in records where record.date >= day && record.date < next {
                costs[CostBucket(record), default: 0] += prices.cost(record) ?? 0
            }
            return Day(date: day, costs: costs)
        }
    }

    /// "the last 7 days", "the last 3 days" or "the last 5 hours".
    public var basis: String? {
        guard window > 0 else { return nil }
        let days = window / 86_400
        if days >= 6.5 { return "the last 7 days" }
        if days >= 1.5 { return "the last \(Int(days.rounded())) days" }
        let hours = max(1, Int((window / 3600).rounded()))
        return hours == 1 ? "the last hour" : "the last \(hours) hours"
    }
}
