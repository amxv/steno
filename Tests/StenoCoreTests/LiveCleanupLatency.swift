import Foundation
import Testing
import StenoCore

/// Opt-in and billable: what Anthropic prompt caching and pre-warming save.
/// Set STENO_LIVE_CLEANUP_LATENCY=1, STENO_LIVE_CLEANUP_MODEL to a Claude ID from
/// `steno models` and STENO_LIVE_CLEANUP_KEY to its key. For each sample it times a
/// request without caching, then a pre-warm followed by a request that reads the cache.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STENO_LIVE_CLEANUP_LATENCY"] == "1"))
func liveCleanupLatency() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let key = env["STENO_LIVE_CLEANUP_KEY"], !key.isEmpty,
          let choice = env["STENO_LIVE_CLEANUP_MODEL"].flatMap(ModelCatalog.cleanup(id:)) else {
        Issue.record("Set STENO_LIVE_CLEANUP_KEY and STENO_LIVE_CLEANUP_MODEL to a catalog ID.")
        return
    }
    let settings = choice.applied(to: CleanupSettings())
    let session = await ProviderSessions().session(for: choice.provider.id)
    let target = CleanupTarget(name: "Notes", style: .plain)
    let samples = [
        ("short", "can you remember me to call the dentist tomorrow"),
        ("medium", mistakeCases[0].raw),
        ("long", qualityCases[0].raw)
    ]
    let rounds = Int(env["STENO_LIVE_CLEANUP_ROUNDS"] ?? "") ?? 3
    func time(_ operation: () async throws -> Void) async throws -> Double {
        let start = ContinuousClock.now
        try await operation()
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }
    for (name, raw) in samples {
        var cold = [Double](), warm = [Double](), prewarm = [Double]()
        for _ in 0..<rounds {
            let plain = CleanupClient(session: session, promptCaching: false)
            cold.append(try await time {
                _ = try await plain.complete(raw, target: target, provider: choice.provider, apiKey: key, settings: settings)
            })
            let cached = CleanupClient(session: session) { usage in
                if usage.cacheReadTokens > 0 { print("CACHE hit \(usage.cacheReadTokens)") }
            }
            prewarm.append(try await time {
                try await cached.prewarm(provider: choice.provider, apiKey: key, settings: settings)
            })
            warm.append(try await time {
                _ = try await cached.complete(raw, target: target, provider: choice.provider, apiKey: key, settings: settings)
            })
        }
        func median(_ values: [Double]) -> String { String(format: "%.2f", values.sorted()[values.count / 2]) }
        print("LATENCY \(choice.id) \(name) uncached=\(median(cold)) cached=\(median(warm)) prewarm=\(median(prewarm)) rounds=\(rounds)")
    }
}
