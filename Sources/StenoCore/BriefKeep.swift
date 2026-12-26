/// Holds one thing for a short while, in memory only. A cancelled dictation waits here, so nothing is
/// left on disk if steno quits or crashes.
public struct BriefKeep<Value> {
    public let window: Duration
    private var kept: (value: Value, until: ContinuousClock.Instant)?

    public init(for window: Duration = .seconds(30)) { self.window = window }

    /// Replaces what was kept before, and starts a new window.
    public mutating func keep(_ value: Value, at now: ContinuousClock.Instant = .now) { kept = (value, now + window) }

    public func holds(at now: ContinuousClock.Instant = .now) -> Bool { kept.map { now < $0.until } ?? false }

    /// Hands the value over. From then on its end is the taker's business, not the window's.
    public mutating func take(at now: ContinuousClock.Instant = .now) -> Value? {
        defer { kept = nil }
        return holds(at: now) ? kept?.value : nil
    }

    /// Drops the value if its window ended. Says whether it did.
    public mutating func expire(at now: ContinuousClock.Instant = .now) -> Bool {
        guard kept != nil, !holds(at: now) else { return false }
        kept = nil
        return true
    }

    public mutating func clear() { kept = nil }
}
