import Foundation

/// The prepaid API credit balance of a Claude Console organization, read from the
/// undocumented endpoints behind the platform.claude.com billing page.
///
/// Amounts stay in the minor units the Console reports, scaled by `exponent`, so a
/// balance is never rounded through floating point. Holds no credential.
public struct ConsoleCredits: Codable, Sendable, Equatable, Identifiable {
    /// The organization's UUID.
    public var organizationID: String
    public var organizationName: String?
    /// ISO 4217 code, `USD` unless the Console reports another.
    public var currency: String
    /// Minor units per major unit are `10^exponent`; 2 for cents.
    public var exponent: Int
    /// The total remaining balance the Console reports, across every grant.
    public var balanceMinor: Int
    /// Unexpired grants with a positive granted amount, soonest expiry first.
    public var grants: [Grant]
    /// Month-to-date spend in UTC, or nil when that optional report was unavailable.
    public var monthToDateSpendMinor: Int?
    public var fetchedAt: Date

    public struct Grant: Codable, Sendable, Equatable, Identifiable {
        public enum Kind: String, Codable, Sendable {
            /// Credit bought in the Console, from `tranches`.
            case purchased
            /// Promotional or subscription credit, from `promo_tranches`.
            case promotional
        }

        public var id: String
        public var name: String?
        /// `program_id`, for example `subscription_api_credit` or `api_credits`.
        public var program: String?
        public var kind: Kind
        public var remainingMinor: Int
        public var grantedMinor: Int
        public var expiresAt: Date?
        /// Products a scoped grant applies to, such as `api`; empty when unscoped.
        public var products: [String]

        public init(id: String, name: String? = nil, program: String? = nil, kind: Kind, remainingMinor: Int,
                    grantedMinor: Int, expiresAt: Date? = nil, products: [String] = []) {
            self.id = id
            self.name = name
            self.program = program
            self.kind = kind
            self.remainingMinor = remainingMinor
            self.grantedMinor = grantedMinor
            self.expiresAt = expiresAt
            self.products = products
        }

        /// The Console's name for the grant, or a label from its kind.
        public var title: String {
            if let name { return name }
            if program == ConsoleCredits.subscriptionProgram { return "Subscription API credit" }
            return kind == .purchased ? "Purchased credit" : "Promotional credit"
        }

        /// Share of the grant already spent, from 0 to 1.
        public var usedFraction: Double {
            guard grantedMinor > 0 else { return 0 }
            return Double(grantedMinor - min(remainingMinor, grantedMinor)) / Double(grantedMinor)
        }
    }

    public static let subscriptionProgram = "subscription_api_credit"

    public var id: String { organizationID }

    public init(organizationID: String = "", organizationName: String? = nil, currency: String = "USD", exponent: Int = 2, balanceMinor: Int,
                grants: [Grant] = [], monthToDateSpendMinor: Int? = nil, fetchedAt: Date) {
        self.organizationID = organizationID
        self.organizationName = organizationName
        self.currency = currency
        self.exponent = exponent
        self.balanceMinor = balanceMinor
        self.grants = grants
        self.monthToDateSpendMinor = monthToDateSpendMinor
        self.fetchedAt = fetchedAt
    }

    /// `minor` in major units, exactly.
    public func amount(_ minor: Int) -> Decimal {
        var scale = Decimal(1)
        for _ in 0..<max(0, exponent) { scale *= 10 }
        return Decimal(minor) / scale
    }

    public var balance: Decimal { amount(balanceMinor) }

    /// `minor` as currency, at the currency's usual precision: cents for USD.
    public func format(_ minor: Int, locale: Locale = .current) -> String {
        amount(minor).formatted(.currency(code: currency).locale(locale))
    }

    /// The organization `id` names, or else the one holding the most credit, first listed on a tie.
    /// An account can have several API organizations, and the first is often empty.
    public static func preferred(in organizations: [ConsoleCredits], id: String?) -> ConsoleCredits? {
        if let id, let chosen = organizations.first(where: { $0.organizationID == id }) { return chosen }
        return organizations.reduce(nil) { best, next in
            guard let best else { return next }
            return next.balanceMinor > best.balanceMinor ? next : best
        }
    }

    /// The soonest-expiring grant that still has credit: the one about to be lost.
    public var nextExpiring: Grant? {
        grants.first { $0.expiresAt != nil && $0.remainingMinor > 0 }
    }
}

extension ConsoleCredits {
    /// A grant's expiry as its UTC calendar date. Console grants expire at UTC
    /// midnight, so the local time zone would shift the day.
    public static func expiryText(_ date: Date, now: Date = .now, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                     timeZone: calendar.timeZone).month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
        return "\(date.formatted(style)) (UTC)"
    }
}

/// Reads the Console's JSON replies. Required fields fail closed with
/// `ConsoleCreditsError.unreadable`; optional details degrade to unknown.
public enum ConsoleCreditsParser {
    public struct Organization: Equatable, Sendable {
        public var id: String
        public var name: String?
    }

    /// API organizations in listed order. Claude.ai chat organizations in the same
    /// list have no Console billing and are skipped.
    public static func organizations(_ data: Data) throws -> [Organization] {
        guard let list = try json(data) as? [Any] else { throw ConsoleCreditsError.unreadable("organizations") }
        return try list.compactMap { value in
            guard let organization = value as? [String: Any] else { throw ConsoleCreditsError.unreadable("organization") }
            guard let capabilities = organization["capabilities"] as? [Any],
                  capabilities.contains(where: { ($0 as? String) == "api" }) else { return nil }
            guard let id = text(organization["uuid"]), id.count <= 64,
                  id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" })
            else { throw ConsoleCreditsError.unreadable("organization ID") }
            return Organization(id: id, name: text(organization["name"]))
        }
    }

    /// The `prepaid/credits` reply. Grants that expired by `now` or never held credit are dropped.
    public static func credits(_ data: Data, organization: Organization, now: Date) throws -> ConsoleCredits {
        guard let credits = try json(data) as? [String: Any] else { throw ConsoleCreditsError.unreadable("credit balance") }
        let currency = text(credits["currency"]) ?? "USD"
        guard currency.count == 3, currency.unicodeScalars.allSatisfy({ (65...90).contains($0.value) })
        else { throw ConsoleCreditsError.unreadable("currency") }
        var exponent = 2
        if let balance = present(credits["balance"]) {
            guard let balance = balance as? [String: Any] else { throw ConsoleCreditsError.unreadable("balance") }
            if let reported = present(balance["credits"]) {
                guard let reported = reported as? [String: Any] else { throw ConsoleCreditsError.unreadable("balance credits") }
                if let value = present(reported["exponent"]) {
                    guard let value = integer(value), (0...4).contains(value)
                    else { throw ConsoleCreditsError.unreadable("currency exponent") }
                    exponent = value
                }
            }
        }
        guard let balance = integer(credits["amount"]) else { throw ConsoleCreditsError.unreadable("credit balance") }

        var grants: [ConsoleCredits.Grant] = []
        for (field, kind) in [("promo_tranches", ConsoleCredits.Grant.Kind.promotional), ("tranches", .purchased)] {
            guard let list = present(credits[field]) else { continue }
            guard let list = list as? [Any] else { throw ConsoleCreditsError.unreadable(field) }
            for (index, raw) in list.enumerated() {
                guard let tranche = raw as? [String: Any] else { throw ConsoleCreditsError.unreadable("credit grant") }
                guard let granted = integer(tranche["granted_amount_minor_units"])
                else { throw ConsoleCreditsError.unreadable("granted credit") }
                guard let remaining = integer(tranche["remaining_amount_minor_units"])
                else { throw ConsoleCreditsError.unreadable("remaining credit") }
                let expiresAt = timestamp(tranche["expires_at"])
                if granted <= 0 { continue }
                if let expiresAt, expiresAt <= now { continue }
                let scope = tranche["scope"] as? [String: Any]
                let products = scope?["kind"] as? String == "scoped"
                    ? ((scope?["applies_to"] as? [Any]) ?? []).compactMap { text(($0 as? [String: Any])?["product"]) }
                    : []
                grants.append(.init(id: text(tranche["id"]) ?? "\(field)-\(index)", name: text(tranche["name"]),
                                    program: text(tranche["program_id"]), kind: kind,
                                    remainingMinor: max(0, remaining), grantedMinor: granted,
                                    expiresAt: expiresAt, products: products))
            }
        }
        // Soonest expiry first; grants without a known expiry last, in reply order.
        let ordered = grants.enumerated().sorted { lhs, rhs in
            switch (lhs.element.expiresAt, rhs.element.expiresAt) {
            case let (l?, r?) where l != r: l < r
            case (_?, nil): true
            case (nil, _?): false
            default: lhs.offset < rhs.offset
            }
        }.map(\.element)
        return ConsoleCredits(organizationID: organization.id, organizationName: organization.name, currency: currency, exponent: exponent,
                              balanceMinor: balance, grants: ordered, fetchedAt: now)
    }

    /// Month-to-date spend in the balance's minor units, or nil when the reply is unusable.
    public static func spend(_ data: Data) -> Int? {
        guard let spend = (try? json(data)) as? [String: Any], let amount = integer(spend["amount"]), amount >= 0
        else { return nil }
        return amount
    }

    private static func json(_ data: Data) throws -> Any {
        do { return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }
        catch { throw ConsoleCreditsError.unreadable("JSON response") }
    }

    private static func present(_ value: Any?) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        return value
    }

    private static func text(_ value: Any?) -> String? {
        guard let value = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
        else { return nil }
        return value
    }

    /// A whole JSON number, never a boolean, fraction or string.
    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(number) else { return nil }
        let int = number.int64Value
        guard NSNumber(value: int) == number, abs(int) <= 9_007_199_254_740_991 else { return nil }
        return Int(int)
    }

    /// An ISO 8601 timestamp, or nil: a malformed expiry is unknown, never a failed refresh.
    static func timestamp(_ value: Any?) -> Date? {
        guard let raw = text(value) else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: raw) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw)
    }
}
