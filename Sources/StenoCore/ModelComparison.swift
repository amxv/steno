import Foundation

/// Your measured usage over a window, and what it would cost on each catalog model.
public struct ModelComparison: Sendable {
    /// What was used in the window, independent of the model that served it.
    public struct Profile: Sendable, Equatable {
        public let window: TimeInterval
        public let speechRequests: Int
        public let audioSeconds: Double
        public let words: Int
        public let cleanupRequests: Int
        /// All prompt tokens, cached or not.
        public let inputTokens: Int
        public let outputTokens: Int
        /// Cleanup requests that came more than 5 minutes after the previous one,
        /// when Anthropic's prompt cache would have expired and been written again.
        public let cacheSessions: Int
        /// Average cached prefix (the fixed instructions) per cleanup request.
        public let cachedPrefixTokens: Double
    }

    public struct Estimate: Sendable, Identifiable, Equatable {
        public let id: String
        public let name: String
        public let provider: String
        /// Projected cost for 30 days, or nil when no price is known.
        public let monthly: Double?
        public let current: Bool
    }

    public static let cacheLifetime: TimeInterval = 5 * 60
    /// The cached instructions measured 2,052 Anthropic tokens. Used when the
    /// window has no Anthropic requests to measure it from.
    public static let defaultPrefixTokens = 2052.0

    public let profile: Profile
    public let speech: [Estimate]
    public let cleanup: [Estimate]

    /// Measures the same window as `CostForecast`: the last 7 days, or since the
    /// first record when that is shorter, and at least an hour. Nil without usage.
    public init?(records: [UsageRecord], prices: PriceBook, transcription: TranscriptionModel,
                 cleanup current: CleanupSettings, now: Date = .now) {
        guard let first = records.map(\.date).min() else { return nil }
        let start = max(now.addingTimeInterval(-CostForecast.maxWindow), first)
        let window = max(now.timeIntervalSince(start), CostForecast.minWindow)
        let recent = records.filter { $0.date >= start && $0.date <= now }
        let speechRecords = recent.filter { $0.task == .speech }
        let cleanupRecords = recent.filter { $0.task == .cleanup }.sorted { $0.date < $1.date }
        // Count cache sessions from Anthropic's own cache writes when the window has
        // them, otherwise from gaps of more than 5 minutes between cleanups.
        var sessions = cleanupRecords.count { ($0.cacheWriteTokens ?? 0) > 0 }
        if !cleanupRecords.contains(where: { $0.providerKind == .anthropic }) {
            var previous: Date?
            for record in cleanupRecords {
                if previous.map({ record.date.timeIntervalSince($0) > Self.cacheLifetime }) ?? true { sessions += 1 }
                previous = record.date
            }
        }
        let cached = cleanupRecords.compactMap { record -> Int? in
            let tokens = (record.cacheReadTokens ?? 0) + (record.cacheWriteTokens ?? 0)
            return tokens > 0 ? tokens : nil
        }
        func total(_ value: (UsageRecord) -> Int?) -> Int { cleanupRecords.compactMap(value).reduce(0, +) }
        profile = Profile(
            window: window, speechRequests: speechRecords.count,
            audioSeconds: speechRecords.compactMap(\.audioSeconds).reduce(0, +),
            words: speechRecords.compactMap(\.words).reduce(0, +), cleanupRequests: cleanupRecords.count,
            inputTokens: total { ($0.inputTokens ?? 0) + ($0.cacheReadTokens ?? 0) + ($0.cacheWriteTokens ?? 0) },
            outputTokens: total(\.outputTokens), cacheSessions: sessions,
            cachedPrefixTokens: cached.isEmpty ? Self.defaultPrefixTokens : Double(cached.reduce(0, +)) / Double(cached.count))
        let scale = CostForecast.month / window
        let profile = profile
        speech = ModelCatalog.transcription.map { choice in
            let rate = prices.price(providerID: choice.providerID, model: choice.model)?.perAudioSecond
            return Estimate(id: choice.model, name: choice.name, provider: Provider.deepInfra.name,
                            monthly: rate.map { $0 * profile.audioSeconds * scale },
                            current: choice.model == transcription.model && choice.providerID == transcription.providerID)
        }.sorted(by: Self.cheapestFirst)
        let currentID = ModelCatalog.cleanupChoice(for: current)?.id
        self.cleanup = ModelCatalog.cleanup.map { choice in
            Estimate(id: choice.id, name: choice.name, provider: choice.provider.name,
                     monthly: Self.cleanupCost(choice, profile: profile, prices: prices).map { $0 * scale },
                     current: choice.id == currentID)
        }.sorted(by: Self.cheapestFirst)
    }

    /// The window's cleanup tokens at `choice`'s prices. On Anthropic the fixed
    /// instructions are written to the cache once per session and read after that.
    static func cleanupCost(_ choice: ModelCatalog.CleanupChoice, profile: Profile, prices: PriceBook) -> Double? {
        let input = Double(profile.inputTokens), output = Double(profile.outputTokens)
        guard choice.provider.kind == .anthropic else {
            guard let price = prices.price(providerID: choice.provider.id, model: choice.model),
                  let inRate = price.inputPerMillion, let outRate = price.outputPerMillion else { return nil }
            return (input * inRate + output * outRate) / 1_000_000
        }
        guard let price = PriceBook.anthropic[choice.model], let inRate = price.inputPerMillion,
              let outRate = price.outputPerMillion else { return nil }
        let readRate = price.cacheReadPerMillion ?? inRate / 10
        let prefix = min(profile.cachedPrefixTokens * Double(profile.cleanupRequests), input)
        let writes = min(profile.cachedPrefixTokens * Double(profile.cacheSessions), prefix)
        let reads = prefix - writes
        let fast = choice.extraBody["speed"] == .string("fast") ? 2.0 : 1.0
        let dollars = (input - prefix) * inRate + writes * inRate * 1.25 + reads * readRate + output * outRate
        return dollars / 1_000_000 * fast
    }

    private static func cheapestFirst(_ a: Estimate, _ b: Estimate) -> Bool {
        switch (a.monthly, b.monthly) {
        case let (x?, y?): x == y ? a.name < b.name : x < y
        case (.some, nil): true
        case (nil, .some): false
        case (nil, nil): a.name < b.name
        }
    }
}
