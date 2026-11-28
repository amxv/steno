import Foundation
import StenoCore

/// `steno credits`: the Claude API balance from the Claude Console. The session key is
/// read from stdin or the Keychain and is never printed.
extension AgentCommands {
    static func credits(_ options: Options) async throws {
        let store = KeychainSecretStore(service: ConsoleCreditsMonitor.keychainService, caches: false)
        let account = ConsoleCreditsMonitor.keychainAccount
        let client = ConsoleCreditsClient.live()
        switch options.positional.dropFirst().first {
        case nil:
            try options.expect(positional: 1, flags: ["--json"])
            // `STENO_CONSOLE_SESSION` replaces the Keychain session, so tests leave it alone.
            let override = ProcessInfo.processInfo.environment["STENO_CONSOLE_SESSION"].flatMap { $0.isEmpty ? nil : $0 }
            var stored = override
            if stored == nil { stored = try await store.key(for: account) }
            guard let stored else { throw ConsoleCreditsError.notConnected }
            let organizations = try await client.fetch(session: try ConsoleSession(parsing: stored))
            if options.json { try printJSON(report(organizations)) } else { print(describe(organizations)) }
        case "connect":
            try options.expect(positional: 2, flags: ["--json"])
            guard let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)
            else { throw ConsoleCreditsError.invalidSession }
            let session = try ConsoleSession(parsing: input)
            let organizations = try await client.fetch(session: session)
            do { try await store.setKey(session.value, for: account) }
            catch { throw ConsoleCreditsMonitorError.keychain }
            if options.json { try printJSON(report(organizations)) }
            else { print("Connected.\n\(describe(organizations))\nA running steno shows it when you open Settings → Usage.") }
        case "disconnect":
            try options.expect(positional: 2, flags: [])
            do { try await store.setKey(nil, for: account) }
            catch { throw ConsoleCreditsMonitorError.keychain }
            ConsoleCreditsCache(file: dataDirectory.appending(path: "console-credits.json")).remove()
            print("Removed the Claude Console session.")
        default:
            throw Failure.usage
        }
    }

    /// The organization the app shows, by the saved choice or the largest balance.
    private static func shown(_ organizations: [ConsoleCredits]) -> ConsoleCredits? {
        let saved = try? SettingsStore(file: dataDirectory.appending(path: "settings.json")).load()
        return ConsoleCredits.preferred(in: organizations, id: saved?.creditsOrganizationID)
    }

    private static func report(_ organizations: [ConsoleCredits]) -> CreditsReportJSON {
        CreditsReportJSON(shownOrganizationID: shown(organizations)?.organizationID, organizations: organizations.map(CreditsJSON.init))
    }

    private static func describe(_ organizations: [ConsoleCredits]) -> String {
        let shown = shown(organizations)?.organizationID
        return organizations.map { describe($0) + ($0.organizationID == shown && organizations.count > 1 ? "\n(shown in steno)" : "") }
            .joined(separator: "\n\n")
    }

    private static func describe(_ credits: ConsoleCredits) -> String {
        var lines = ["Claude API balance: \(credits.format(credits.balanceMinor))"
                     + (credits.organizationName.map { " (\($0))" } ?? "")]
        lines.append("Spent this month (UTC): " + (credits.monthToDateSpendMinor.map { credits.format($0) } ?? "unavailable"))
        if !credits.grants.isEmpty {
            lines.append("Grants, soonest expiry first:")
            for grant in credits.grants {
                let expiry = grant.expiresAt.map { "expires \(ConsoleCredits.expiryText($0))" } ?? "no expiry reported"
                lines.append("  \(grant.title)  \(grant.kind.rawValue)\(grant.program.map { "/\($0)" } ?? "")  "
                             + "\(credits.format(grant.remainingMinor)) of \(credits.format(grant.grantedMinor)) left  \(expiry)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct CreditsReportJSON: Encodable {
    let shownOrganizationID: String?
    let organizations: [CreditsJSON]
}

/// Amounts in major units, with the minor units and exponent the Console reported.
struct CreditsJSON: Encodable {
    struct Grant: Encodable {
        let id: String, title: String, name: String?, program: String?, kind: String
        let remaining: Decimal, granted: Decimal, remainingMinorUnits: Int, grantedMinorUnits: Int
        let expiresAt: Date?, products: [String]
    }

    let organizationID: String
    let organization: String?
    let currency: String
    let exponent: Int
    let balance: Decimal
    let balanceMinorUnits: Int
    let monthToDateSpend: Decimal?
    let fetchedAt: Date
    let grants: [Grant]

    init(_ credits: ConsoleCredits) {
        organizationID = credits.organizationID
        organization = credits.organizationName
        currency = credits.currency
        exponent = credits.exponent
        balance = credits.balance
        balanceMinorUnits = credits.balanceMinor
        monthToDateSpend = credits.monthToDateSpendMinor.map(credits.amount)
        fetchedAt = credits.fetchedAt
        grants = credits.grants.map {
            Grant(id: $0.id, title: $0.title, name: $0.name, program: $0.program, kind: $0.kind.rawValue,
                  remaining: credits.amount($0.remainingMinor), granted: credits.amount($0.grantedMinor),
                  remainingMinorUnits: $0.remainingMinor, grantedMinorUnits: $0.grantedMinor,
                  expiresAt: $0.expiresAt, products: $0.products)
        }
    }
}
