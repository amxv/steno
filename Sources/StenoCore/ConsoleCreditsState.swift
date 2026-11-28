import Foundation

/// What steno knows about the Console balance: the last good reading and the
/// latest refresh's outcome. Pure, so the menu bar and Usage tab agree.
public struct ConsoleCreditsState: Sendable, Equatable {
    /// Nil until the Keychain has been checked at launch.
    public var connected: Bool?
    /// The last successful reading of every readable API organization, kept through later failures.
    public var organizations: [ConsoleCredits]
    /// The organization the user picked; nil picks the one holding the most credit.
    public var selectedID: String?
    /// The latest refresh's failure, cleared by a success.
    public var error: ConsoleCreditsError?
    public var lastAttempt: Date?
    public var refreshing = false

    /// A reading older than this is stale even without a failure.
    public static let staleAfter: TimeInterval = 60 * 60
    /// Scheduled refreshes run this far apart.
    public static let interval: TimeInterval = 30 * 60

    public init(connected: Bool? = nil, credits: ConsoleCredits? = nil, error: ConsoleCreditsError? = nil,
                lastAttempt: Date? = nil, refreshing: Bool = false) {
        self.init(connected: connected, organizations: credits.map { [$0] } ?? [], error: error,
                  lastAttempt: lastAttempt, refreshing: refreshing)
    }

    public init(connected: Bool?, organizations: [ConsoleCredits], selectedID: String? = nil,
                error: ConsoleCreditsError? = nil, lastAttempt: Date? = nil, refreshing: Bool = false) {
        self.connected = connected
        self.organizations = organizations
        self.selectedID = selectedID
        self.error = error
        self.lastAttempt = lastAttempt
        self.refreshing = refreshing
    }

    /// The organization shown in the menu bar and at the top of the Usage tab.
    public var credits: ConsoleCredits? { ConsoleCredits.preferred(in: organizations, id: selectedID) }

    public enum Trigger: Sendable { case launch, scheduled, menuOpened, usageTab, manual }

    /// Whether `trigger` should start a request now. Automatic triggers stay quiet
    /// for a session the Console already rejected and back off after rate limiting.
    public func shouldRefresh(_ trigger: Trigger, now: Date) -> Bool {
        guard connected == true, !refreshing else { return false }
        if trigger == .manual { return true }
        if error?.needsNewSession == true { return false }
        guard let lastAttempt else { return true }
        let age = now.timeIntervalSince(lastAttempt)
        if error == .rateLimited, age < 15 * 60 { return false }
        switch trigger {
        case .manual, .launch: return true
        case .usageTab: return age >= 2 * 60
        case .menuOpened: return age >= 5 * 60
        case .scheduled: return age >= Self.interval - 30
        }
    }

    /// The reading is old, or the latest refresh failed.
    public func isStale(now: Date) -> Bool {
        guard let credits else { return false }
        return error != nil || now.timeIntervalSince(credits.fetchedAt) >= Self.staleAfter
    }

    /// The balance as it appears next to the menu bar icon. Nil hides it: steno shows
    /// nothing for a Console session that was never connected.
    public func menuBarText(locale: Locale = .current) -> String? {
        guard connected == true else { return nil }
        guard let credits else {
            // Unknown, never zero: a dash until a reading arrives.
            return error == nil ? "$…" : "$–"
        }
        return credits.format(credits.balanceMinor, locale: locale)
    }

    /// One line for the menu: what is shown and why it might be out of date.
    public func menuDetail(now: Date, locale: Locale = .current) -> String {
        if let error, error.needsNewSession { return "Session expired. Reconnect in Settings → Usage." }
        guard let credits else {
            if let error { return "Unavailable: \(error.localizedDescription)" }
            return "Checking the Claude Console…"
        }
        var parts: [String] = []
        if let error {
            parts.append("Couldn't refresh (\(Self.short(error)))")
        }
        if organizations.count > 1, let name = credits.organizationName { parts.append(name) }
        parts.append("Updated \(Self.age(of: credits.fetchedAt, now: now))")
        if let next = credits.nextExpiring, let date = next.expiresAt {
            parts.append("\(credits.format(next.remainingMinor, locale: locale)) expires \(ConsoleCredits.expiryText(date, now: now, locale: locale))")
        }
        return parts.joined(separator: " · ")
    }

    static func short(_ error: ConsoleCreditsError) -> String {
        switch error {
        case .notConnected, .invalidSession, .sessionExpired: "session expired"
        case .noAPIOrganization: "no API organization"
        case .billingDenied: "billing access denied"
        case .rateLimited: "rate limited"
        case .unavailable, .http: "Console unavailable"
        case .unreadable: "unexpected reply"
        case .network: "offline"
        case .timeout: "timed out"
        }
    }

    /// "just now", "5 min ago", "3 h ago" or a date.
    public static func age(of date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// The last good reading on disk, so a relaunch shows a balance at once, marked
/// with its age. It holds amounts and the organization name, never the session.
public struct ConsoleCreditsCache: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }

    public func load() -> [ConsoleCredits] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ConsoleCredits].self, from: data)) ?? []
    }

    public func save(_ credits: [ConsoleCredits]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(credits).write(to: file, options: [.atomic])
    }

    public func remove() {
        try? FileManager.default.removeItem(at: file)
    }
}
