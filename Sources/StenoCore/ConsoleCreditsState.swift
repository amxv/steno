import Foundation

/// What steno knows about the Console balance: the last good reading and the
/// latest refresh's outcome. Pure, so the menu and Usage tab agree.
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
    /// Opening the menu refreshes unless an attempt ended this recently, so quickly
    /// reopening it doesn't repeat the request.
    public static let menuOpenDebounce: TimeInterval = 3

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

    /// The organization shown in the menu and at the top of the Usage tab.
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
        case .menuOpened: return age >= Self.menuOpenDebounce
        case .scheduled: return age >= Self.interval - 30
        }
    }

    /// The reading is old, or the latest refresh failed.
    public func isStale(now: Date) -> Bool {
        guard let credits else { return false }
        return error != nil || now.timeIntervalSince(credits.fetchedAt) >= Self.staleAfter
    }

    /// The balance in the menu's single Claude API balance row. Nil hides the row:
    /// steno shows nothing for a Console session that was never connected.
    public func menuText(locale: Locale = .current) -> String? {
        guard connected == true else { return nil }
        guard let credits else {
            // Unknown, never zero: a dash until a reading arrives.
            return error == nil ? "$…" : "$–"
        }
        return credits.format(credits.balanceMinor, locale: locale)
    }

    /// The menu row as drawn: its title and whether it is dimmed. Nil hides the row.
    /// Refreshing doesn't change it, so the open menu redraws only for a new reading.
    public func menuRow(now: Date, locale: Locale = .current) -> MenuRow? {
        guard let text = menuText(locale: locale) else { return nil }
        // A dimmed row is out of date or unknown.
        return MenuRow(title: "Claude API balance: \(text)", dimmed: credits == nil || isStale(now: now))
    }

    public struct MenuRow: Sendable, Equatable {
        public var title: String
        public var dimmed: Bool
        public init(title: String, dimmed: Bool) {
            self.title = title
            self.dimmed = dimmed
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
