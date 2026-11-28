import Foundation
import Testing
@testable import StenoCore

// Synthetic fixtures in the shape of the platform.claude.com billing replies.
private let now = Date(timeIntervalSince1970: 1_791_849_600) // 2026-10-13 00:00 UTC
private let chatOrg = "11111111-1111-4111-8111-111111111111"
private let apiOrg = "22222222-2222-4222-8222-222222222222"
private let otherOrg = "33333333-3333-4333-8333-333333333333"
private let us = Locale(identifier: "en_US")
private let session = try! ConsoleSession(parsing: "sk-ant-sid01-synthetic-session-value")

private let organizationsReply = """
[{"uuid":"\(chatOrg)","name":"Synthetic Chat Org","capabilities":["chat","claude_max"]},
 {"uuid":"\(apiOrg)","name":"Synthetic API Org","capabilities":["api","api_individual"]}]
"""

private let creditsReply = """
{"amount":18725,"currency":"USD","balance":{"money":null,"credits":{"amount_minor":18725,"exponent":2}},
 "tranches":[{"remaining_amount_minor_units":6250,"currency":"USD","expires_at":"2027-05-01T00:00:00Z",
   "granted_amount_minor_units":10000,"program_id":"api_credits","name":null,"id":"purchase",
   "scope":{"kind":"unscoped","applies_to":[]}}],
 "promo_tranches":[{"remaining_amount_minor_units":12475,"currency":"USD","expires_at":"2026-10-28T00:00:00Z",
   "granted_amount_minor_units":20000,"program_id":"subscription_api_credit","name":"API credit (Max 20x)",
   "id":"promo","scope":{"kind":"scoped","applies_to":[{"product":"api"},{"product":"agent_sdk"}]}}]}
"""

private func grant(_ name: String?, program: String, remaining: Int, granted: Int, expires: String?) -> String {
    let name = name.map { "\"\($0)\"" } ?? "null"
    let expires = expires.map { "\"\($0)\"" } ?? "null"
    return #"{"remaining_amount_minor_units":\#(remaining),"granted_amount_minor_units":\#(granted),"expires_at":\#(expires),"program_id":"\#(program)","name":\#(name)}"#
}

private func creditsJSON(amount: Int = 18725, exponent: Int = 2, promo: [String] = [], purchased: [String] = []) -> String {
    #"{"amount":\#(amount),"currency":"USD","balance":{"credits":{"exponent":\#(exponent)}},"promo_tranches":[\#(promo.joined(separator: ","))],"tranches":[\#(purchased.joined(separator: ","))]}"#
}

/// Answers the three billing endpoints and records each request.
private actor Console {
    var organizations: String
    var organizationsStatus = 200
    var credits: String
    var creditsStatus: [String: Int] = [:]
    var creditsBody: [String: String] = [:]
    var spend = #"{"amount":4321,"resets_at":"2026-11-01T00:00:00Z"}"#
    var spendStatus = 200
    private(set) var requests: [URLRequest] = []
    var paths: [String] { requests.compactMap { $0.url?.path } }

    init(organizations: String = organizationsReply, credits: String = creditsReply) {
        self.organizations = organizations
        self.credits = credits
    }

    func set(_ update: @Sendable (isolated Console) -> Void) { update(self) }

    func answer(_ request: URLRequest) -> (Data, URLResponse) {
        requests.append(request)
        let url = request.url!
        let parts = url.path.split(separator: "/").map(String.init)
        var status = 200, body = ""
        if parts == ["api", "organizations"] {
            (status, body) = (organizationsStatus, organizations)
        } else if parts.count == 5, parts[3] == "prepaid", parts[4] == "credits" {
            (status, body) = (creditsStatus[parts[2]] ?? 200, creditsBody[parts[2]] ?? credits)
        } else if parts.count == 4, parts[3] == "current_spend" {
            (status, body) = (spendStatus, spend)
        } else {
            status = 404
        }
        if status != 200, body == organizations || body == credits || body == spend {
            body = #"{"type":"error","error":{"type":"permission_error","message":"Forbidden"}}"#
        }
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    nonisolated var client: ConsoleCreditsClient { ConsoleCreditsClient { try await self.answer($0) } }
}

private func fetchAll(_ console: Console) async throws -> [ConsoleCredits] {
    try await console.client.fetch(session: session, now: now)
}

/// The only readable organization in single-organization fixtures.
private func fetch(_ console: Console) async throws -> ConsoleCredits {
    let organizations = try await fetchAll(console)
    #expect(organizations.count == 1)
    return organizations[0]
}

@Test func readsBalanceGrantsAndSpendFromTheAPIOrganization() async throws {
    let console = Console()
    let credits = try await fetch(console)
    #expect(credits.balanceMinor == 18725)
    #expect(credits.balance == Decimal(string: "187.25"))
    #expect(credits.format(credits.balanceMinor, locale: us) == "$187.25")
    #expect(credits.currency == "USD")
    #expect(credits.organizationName == "Synthetic API Org")
    #expect(credits.organizationID == apiOrg)
    #expect(credits.monthToDateSpendMinor == 4321)
    #expect(credits.fetchedAt == now)
    #expect(credits.grants.map(\.id) == ["promo", "purchase"])
    let promo = credits.grants[0]
    #expect(promo.kind == .promotional)
    #expect(promo.title == "API credit (Max 20x)")
    #expect(promo.products == ["api", "agent_sdk"])
    #expect(abs(promo.usedFraction - 0.37625) < 1e-9)
    let purchase = credits.grants[1]
    #expect(purchase.kind == .purchased)
    #expect(purchase.title == "Purchased credit")
    #expect(purchase.products.isEmpty)
    #expect(credits.nextExpiring?.id == "promo")
    // Billing requests go to the API organization, never the chat organization listed first.
    #expect(await console.paths == ["/api/organizations", "/api/organizations/\(apiOrg)/prepaid/credits",
                                    "/api/organizations/\(apiOrg)/current_spend"])
}

@Test func sendsOnlyReadOnlyRequestsWithTheSessionCookie() async throws {
    let console = Console()
    _ = try await fetch(console)
    for request in await console.requests {
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.url?.scheme == "https")
        #expect(request.url?.host == "platform.claude.com")
        #expect(request.value(forHTTPHeaderField: "Cookie") == "sessionKey=sk-ant-sid01-synthetic-session-value")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.httpShouldHandleCookies == false)
    }
}

@Test func aForbiddenOrganizationFallsThroughToTheNextReadableOne() async throws {
    let console = Console(organizations: """
    [{"uuid":"\(apiOrg)","name":"Member Org","capabilities":["api"]},
     {"uuid":"\(otherOrg)","name":"Owner Org","capabilities":["api"]}]
    """)
    await console.set { $0.creditsStatus[apiOrg] = 403 }
    let credits = try await fetch(console)
    #expect(credits.organizationName == "Owner Org")
    #expect(await console.paths == ["/api/organizations", "/api/organizations/\(apiOrg)/prepaid/credits",
                                    "/api/organizations/\(otherOrg)/prepaid/credits",
                                    "/api/organizations/\(otherOrg)/current_spend"])
    await console.set { $0.creditsStatus[otherOrg] = 403 }
    await #expect(throws: ConsoleCreditsError.billingDenied) { try await fetch(console) }
}

@Test func anAccountWithoutAnAPIOrganizationStopsBeforeBilling() async {
    let console = Console(organizations: #"[{"uuid":"\#(chatOrg)","name":"Chat","capabilities":["chat"]}]"#)
    await #expect(throws: ConsoleCreditsError.noAPIOrganization) { try await fetch(console) }
    #expect(await console.paths == ["/api/organizations"])
}

@Test func rejectedSessionsReportExpiry() async {
    for status in [401, 403] {
        let console = Console()
        await console.set { $0.organizationsStatus = status }
        await #expect(throws: ConsoleCreditsError.sessionExpired) { try await fetch(console) }
    }
    // The Console tags a dead session on billing endpoints too; that is not a billing permission problem.
    let console = Console()
    await console.set {
        $0.creditsStatus[apiOrg] = 403
        $0.creditsBody[apiOrg] = #"{"type":"error","error":{"type":"permission_error","message":"Invalid authorization","details":{"error_code":"account_session_invalid"}}}"#
    }
    await #expect(throws: ConsoleCreditsError.sessionExpired) { try await fetch(console) }
}

@Test func creditFailuresMapToTheirStates() async {
    for (status, error) in [(429, ConsoleCreditsError.rateLimited), (500, .unavailable), (503, .unavailable),
                            (504, .timeout), (302, .http(302)), (404, .http(404))] {
        let console = Console()
        await console.set { $0.creditsStatus[apiOrg] = status }
        await #expect(throws: error) { try await fetch(console) }
    }
    let offline = ConsoleCreditsClient { _ in throw URLError(.notConnectedToInternet) }
    await #expect(throws: ConsoleCreditsError.network) { try await offline.fetch(session: session, now: now) }
    let slow = ConsoleCreditsClient { _ in throw URLError(.timedOut) }
    await #expect(throws: ConsoleCreditsError.timeout) { try await slow.fetch(session: session, now: now) }
    let cancelled = ConsoleCreditsClient { _ in throw URLError(.cancelled) }
    await #expect(throws: CancellationError.self) { try await cancelled.fetch(session: session, now: now) }
}

@Test func unavailableSpendKeepsTheBalance() async throws {
    for (status, body) in [(500, "{}"), (200, "not json"), (200, #"{"amount":"4321"}"#), (200, #"{"amount":-1}"#),
                           (200, #"{"amount":43.21}"#), (401, "{}"), (403, "{}"), (429, "{}")] {
        let console = Console()
        await console.set { $0.spendStatus = status; $0.spend = body }
        let credits = try await fetch(console)
        #expect(credits.balanceMinor == 18725)
        #expect(credits.monthToDateSpendMinor == nil)
    }
}

@Test func malformedRequiredFieldsFailClosed() async {
    for body in [#"{"amount":null,"currency":"USD"}"#, #"{"amount":"18725"}"#, #"{"amount":187.25}"#,
                 #"{"amount":1e99}"#, #"{"amount":true}"#, #"{"amount":18725,"tranches":{}}"#,
                 #"{"amount":18725,"currency":"usd"}"#, #"{"amount":18725,"balance":{"credits":{"exponent":9}}}"#,
                 #"{"amount":18725,"tranches":[{"granted_amount_minor_units":100}]}"#, "[]", "<html>"] {
        let console = Console(credits: body)
        await #expect(throws: ConsoleCreditsError.self) { try await fetch(console) }
    }
    let badID = Console(organizations: #"[{"uuid":"../../x","capabilities":["api"]}]"#)
    await #expect(throws: ConsoleCreditsError.unreadable("organization ID")) { try await fetch(badID) }
    #expect(await badID.paths == ["/api/organizations"])
}

@Test func amountsUseTheReportedExponent() async throws {
    let console = Console(credits: creditsJSON(amount: 187_250, exponent: 3, promo: [
        grant(nil, program: "subscription_api_credit", remaining: 124_750, granted: 200_000, expires: "2026-10-28T00:00:00Z"),
    ]))
    await console.set { $0.spend = #"{"amount":43210}"# }
    let credits = try await fetch(console)
    #expect(credits.balance == Decimal(string: "187.25"))
    #expect(credits.format(credits.balanceMinor, locale: us) == "$187.25")
    #expect(credits.format(credits.monthToDateSpendMinor!, locale: us) == "$43.21")
    #expect(credits.grants.first?.title == "Subscription API credit")
    #expect(credits.format(credits.grants[0].remainingMinor, locale: us) == "$124.75")
}

@Test func expiredAndEmptyGrantsDropOutAndUnknownExpiriesSortLast() async throws {
    let console = Console(credits: creditsJSON(promo: [
        // Expiring exactly now counts as expired.
        grant("Expired", program: "subscription_api_credit", remaining: 5000, granted: 10000, expires: "2026-10-13T00:00:00Z"),
        grant("Never granted", program: "promo", remaining: 0, granted: 0, expires: "2026-12-01T00:00:00Z"),
        grant("Launch", program: "promo", remaining: 1000, granted: 1000, expires: "2026-10-31Tnot-a-date"),
        grant("Spent", program: "subscription_api_credit", remaining: -5, granted: 5000, expires: "2026-10-20T00:00:00Z"),
        grant("Later", program: "promo", remaining: 300, granted: 500, expires: "2026-11-02T12:30:00.250Z"),
    ], purchased: [
        grant(nil, program: "api_credits", remaining: 2500, granted: 5000, expires: nil),
    ]))
    let credits = try await fetch(console)
    #expect(credits.grants.map(\.title) == ["Spent", "Later", "Launch", "Purchased credit"])
    #expect(credits.grants[0].remainingMinor == 0)
    #expect(credits.grants[0].usedFraction == 1)
    #expect(credits.grants[2].expiresAt == nil)
    // The exhausted grant is not the one about to be lost.
    #expect(credits.nextExpiring?.title == "Later")
}

@Test func aZeroBalanceIsARealReading() async throws {
    let credits = try await fetch(Console(credits: creditsJSON(amount: 0)))
    #expect(credits.balanceMinor == 0)
    #expect(credits.grants.isEmpty)
    let state = ConsoleCreditsState(connected: true, credits: credits, lastAttempt: now)
    #expect(state.menuText(locale: us) == "$0.00")
    // Unknown is never shown as zero.
    #expect(ConsoleCreditsState(connected: true, error: .network).menuText(locale: us) == "$–")
    #expect(ConsoleCreditsState(connected: true).menuText(locale: us) == "$…")
}

@Test func expiryDatesAreUTCCalendarDays() {
    let october = ConsoleCreditsParser.timestamp("2026-10-28T00:00:00Z")!
    #expect(ConsoleCredits.expiryText(october, now: now, locale: us) == "Oct 28 (UTC)")
    let nextYear = ConsoleCreditsParser.timestamp("2027-05-01T00:00:00Z")!
    #expect(ConsoleCredits.expiryText(nextYear, now: now, locale: us) == "May 1, 2027 (UTC)")
}

@Test func sessionInputAcceptsTheCookieValueOrHeader() throws {
    let value = "sk-ant-sid01-AbC_dEf-123456789=="
    #expect(try ConsoleSession(parsing: value).value == value)
    #expect(try ConsoleSession(parsing: "  \(value)\n").value == value)
    #expect(try ConsoleSession(parsing: "sessionKey=\(value)").value == value)
    #expect(try ConsoleSession(parsing: "Cookie: anthropic-device-id=abc; sessionKey=\(value); lastActiveOrg=x").value == value)
    #expect(try ConsoleSession(parsing: value).cookieHeader == "sessionKey=\(value)")
    for bad in ["", "short", "sk-ant-sid01-has space-1234567", "sk-ant-sid01-line\r\nX-Evil: 1",
                "sk-ant-sid01-semi;colon-123456", "other=value; another=thing", "sk-ant-sid01-\"quoted\"-1234"] {
        #expect(throws: ConsoleCreditsError.invalidSession) { try ConsoleSession(parsing: bad) }
    }
}

@Test func sessionNeverAppearsInDescriptionsErrorsOrTheCache() throws {
    let value = "sk-ant-sid01-secret-material-0123456789"
    let session = try ConsoleSession(parsing: value)
    #expect(!String(describing: session).contains(value))
    #expect(!String(reflecting: session).contains(value))
    #expect(!"\(session)".contains(value))
    let errors: [ConsoleCreditsError] = [.notConnected, .invalidSession, .sessionExpired, .noAPIOrganization, .billingDenied,
                                          .rateLimited, .unavailable, .http(500), .unreadable("x"), .network, .timeout]
    for error in errors { #expect(error.localizedDescription.contains("sk-ant") == false) }

    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = ConsoleCreditsCache(file: folder.appending(path: "console-credits.json"))
    #expect(cache.load().isEmpty)
    let credits = ConsoleCredits(organizationID: apiOrg, organizationName: "Org", balanceMinor: 18725, grants: [
        .init(id: "g", name: "API credit", program: "subscription_api_credit", kind: .promotional, remainingMinor: 1,
              grantedMinor: 2, expiresAt: now, products: ["api"]),
    ], monthToDateSpendMinor: 10, fetchedAt: now)
    try cache.save([credits])
    #expect(cache.load() == [credits])
    #expect(!(try String(contentsOf: cache.file, encoding: .utf8)).contains("sk-ant"))
    cache.remove()
    #expect(cache.load().isEmpty)
}

@Test func refreshesStayQuietWithoutASessionOrAfterRejection() {
    let fresh = ConsoleCredits(balanceMinor: 100, fetchedAt: now)
    #expect(!ConsoleCreditsState().shouldRefresh(.launch, now: now))
    #expect(!ConsoleCreditsState(connected: false).shouldRefresh(.manual, now: now))
    #expect(ConsoleCreditsState(connected: true).shouldRefresh(.launch, now: now))
    #expect(!ConsoleCreditsState(connected: true, refreshing: true).shouldRefresh(.manual, now: now))

    let recent = ConsoleCreditsState(connected: true, credits: fresh, lastAttempt: now)
    #expect(recent.shouldRefresh(.manual, now: now))
    // Every menu open fetches, apart from a short debounce against quick reopens.
    #expect(!recent.shouldRefresh(.menuOpened, now: now.addingTimeInterval(1)))
    #expect(recent.shouldRefresh(.menuOpened, now: now.addingTimeInterval(ConsoleCreditsState.menuOpenDebounce)))
    #expect(recent.shouldRefresh(.menuOpened, now: now.addingTimeInterval(60)))
    #expect(ConsoleCreditsState.menuOpenDebounce <= 5)
    #expect(!recent.shouldRefresh(.usageTab, now: now.addingTimeInterval(60)))
    #expect(recent.shouldRefresh(.usageTab, now: now.addingTimeInterval(2 * 60)))
    #expect(!recent.shouldRefresh(.scheduled, now: now.addingTimeInterval(20 * 60)))
    #expect(recent.shouldRefresh(.scheduled, now: now.addingTimeInterval(30 * 60)))

    // A rejected session waits for the user; only an explicit refresh tries it.
    let expired = ConsoleCreditsState(connected: true, credits: fresh, error: .sessionExpired, lastAttempt: now)
    #expect(!expired.shouldRefresh(.scheduled, now: now.addingTimeInterval(86_400)))
    #expect(!expired.shouldRefresh(.menuOpened, now: now.addingTimeInterval(86_400)))
    #expect(expired.shouldRefresh(.manual, now: now))

    let limited = ConsoleCreditsState(connected: true, error: .rateLimited, lastAttempt: now)
    #expect(!limited.shouldRefresh(.usageTab, now: now.addingTimeInterval(10 * 60)))
    #expect(limited.shouldRefresh(.usageTab, now: now.addingTimeInterval(15 * 60)))
    #expect(!limited.shouldRefresh(.menuOpened, now: now.addingTimeInterval(10 * 60)))
    #expect(limited.shouldRefresh(.menuOpened, now: now.addingTimeInterval(15 * 60)))

    // A failure that isn't a rejection or a rate limit retries on the next open.
    let offline = ConsoleCreditsState(connected: true, credits: fresh, error: .network, lastAttempt: now)
    #expect(offline.shouldRefresh(.menuOpened, now: now.addingTimeInterval(60)))
    #expect(!ConsoleCreditsState(connected: false).shouldRefresh(.menuOpened, now: now))
}

@Test func menuRowChangesOnlyForANewReading() {
    let credits = ConsoleCredits(balanceMinor: 18725, fetchedAt: now)
    #expect(ConsoleCreditsState().menuRow(now: now) == nil)
    #expect(ConsoleCreditsState(connected: false, credits: credits).menuRow(now: now) == nil)

    let current = ConsoleCreditsState(connected: true, credits: credits, lastAttempt: now)
    let row = current.menuRow(now: now, locale: us)
    #expect(row == .init(title: "Claude API balance: $187.25", dimmed: false))
    // Starting a refresh leaves the open menu's row as it is.
    var refreshing = current
    refreshing.refreshing = true
    #expect(refreshing.menuRow(now: now, locale: us) == row)

    var updated = current
    updated.organizations = [ConsoleCredits(balanceMinor: 18000, fetchedAt: now)]
    #expect(updated.menuRow(now: now, locale: us) == .init(title: "Claude API balance: $180.00", dimmed: false))

    var failed = current
    failed.error = .network
    #expect(failed.menuRow(now: now, locale: us) == .init(title: "Claude API balance: $187.25", dimmed: true))
    #expect(current.menuRow(now: now.addingTimeInterval(60 * 60), locale: us)?.dimmed == true)
    #expect(ConsoleCreditsState(connected: true, error: .network).menuRow(now: now, locale: us)
        == .init(title: "Claude API balance: $–", dimmed: true))
}

@Test func staleAndErrorStatesExplainThemselves() {
    let credits = ConsoleCredits(balanceMinor: 18725, grants: [
        .init(id: "p", kind: .promotional, remainingMinor: 12475, grantedMinor: 20000,
              expiresAt: ConsoleCreditsParser.timestamp("2026-10-28T00:00:00Z")),
    ], fetchedAt: now)
    #expect(ConsoleCreditsState().menuText() == nil)
    #expect(ConsoleCreditsState(connected: false, credits: credits).menuText() == nil)

    let current = ConsoleCreditsState(connected: true, credits: credits, lastAttempt: now)
    #expect(!current.isStale(now: now.addingTimeInterval(59 * 60)))
    #expect(current.isStale(now: now.addingTimeInterval(60 * 60)))

    var failed = current
    failed.error = .network
    #expect(failed.isStale(now: now))
    #expect(failed.menuText(locale: us) == "$187.25")

    var expired = current
    expired.error = .sessionExpired
    #expect(expired.isStale(now: now))
    #expect(ConsoleCreditsState(connected: true, error: .billingDenied).menuText(locale: us) == "$–")
}

@Test func settingsFromTheMenuBarAmountReleaseStillLoad() throws {
    let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"schemaVersion":1,"showCreditsInMenuBar":true,"creditsOrganizationID":"org"}"#.utf8))
    #expect(old.creditsOrganizationID == "org")
}

@Test func everyAPIOrganizationIsReadAndTheFundedOneIsShown() async throws {
    // Accounts often list an empty API organization before the one holding subscription credit.
    let console = Console(organizations: """
    [{"uuid":"\(chatOrg)","name":"Chat","capabilities":["chat"]},
     {"uuid":"\(apiOrg)","name":"Empty Org","capabilities":["api"]},
     {"uuid":"\(otherOrg)","name":"Funded Org","capabilities":["api","api_individual"]}]
    """)
    await console.set { $0.creditsBody[apiOrg] = creditsJSON(amount: 0) }
    let organizations = try await fetchAll(console)
    #expect(organizations.map(\.organizationName) == ["Empty Org", "Funded Org"])
    #expect(organizations.map(\.balanceMinor) == [0, 18725])
    #expect(await console.paths == ["/api/organizations",
                                    "/api/organizations/\(apiOrg)/prepaid/credits", "/api/organizations/\(apiOrg)/current_spend",
                                    "/api/organizations/\(otherOrg)/prepaid/credits", "/api/organizations/\(otherOrg)/current_spend"])
    #expect(ConsoleCredits.preferred(in: organizations, id: nil)?.organizationName == "Funded Org")
    #expect(ConsoleCredits.preferred(in: organizations, id: apiOrg)?.organizationName == "Empty Org")
    // A saved choice that no longer exists falls back to the largest balance.
    #expect(ConsoleCredits.preferred(in: organizations, id: "gone")?.organizationName == "Funded Org")
    #expect(ConsoleCredits.preferred(in: [], id: nil) == nil)

    var state = ConsoleCreditsState(connected: true, organizations: organizations, lastAttempt: now)
    #expect(state.menuText(locale: us) == "$187.25")
    state.selectedID = apiOrg
    #expect(state.menuText(locale: us) == "$0.00")

    // Ties keep the first listed organization.
    let tied = organizations.map { var copy = $0; copy.balanceMinor = 5; return copy }
    #expect(ConsoleCredits.preferred(in: tied, id: nil)?.organizationName == "Empty Org")
}

@Test func organizationReadsAreCapped() async throws {
    let ids = (0..<10).map { String(format: "44444444-4444-4444-8444-%012d", $0) }
    let list = ids.map { #"{"uuid":"\#($0)","name":"Org","capabilities":["api"]}"# }.joined(separator: ",")
    let console = Console(organizations: "[\(list)]")
    let organizations = try await fetchAll(console)
    #expect(organizations.count == ConsoleCreditsClient.organizationLimit)
    #expect(await console.paths.count == 1 + 2 * ConsoleCreditsClient.organizationLimit)
}
