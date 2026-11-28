import Foundation

public enum ConsoleCreditsError: LocalizedError, Equatable, Sendable {
    /// No Console session is saved.
    case notConnected
    /// The entered text holds no usable `sessionKey`.
    case invalidSession
    /// The Console rejected the session: signed out, expired or revoked.
    case sessionExpired
    case noAPIOrganization
    case billingDenied
    case rateLimited
    case unavailable
    case http(Int)
    /// A required field had an unexpected shape. The Console format may have changed.
    case unreadable(String)
    case network
    case timeout

    public var errorDescription: String? {
        switch self {
        case .notConnected: "Connect your Claude Console session to show the Claude API balance."
        case .invalidSession: "Enter the value of the sessionKey cookie from platform.claude.com, or a Cookie header that contains it."
        case .sessionExpired: "The Claude Console session expired. Sign in at platform.claude.com and connect a fresh session key."
        case .noAPIOrganization: "This Claude account has no Claude Console API organization."
        case .billingDenied: "Claude Console billing access was denied. Ask the organization owner for billing access."
        case .rateLimited: "The Claude Console is rate limiting requests. steno will try again later."
        case .unavailable: "The Claude Console is unavailable. steno will try again later."
        case .http(let status): "The Claude Console returned HTTP \(status)."
        case .unreadable(let field): "Could not read the Claude Console \(field). The Console format may have changed."
        case .network: "The Claude Console could not be reached."
        case .timeout: "The Claude Console request timed out."
        }
    }

    /// The saved session can't work again until the user connects a new one.
    public var needsNewSession: Bool { self == .sessionExpired || self == .notConnected }
}

/// The `sessionKey` cookie of a signed-in platform.claude.com browser session.
/// Its description is redacted so it never lands in a log or error message.
public struct ConsoleSession: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let value: String

    /// Accepts the cookie value alone, `sessionKey=…`, or a whole Cookie header.
    public init(parsing input: String) throws {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("cookie:") { text = String(text.dropFirst(7)) }
        let pairs = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        let named = pairs.compactMap { pair -> String? in
            guard let equals = pair.firstIndex(of: "="), pair[..<equals].trimmingCharacters(in: .whitespaces) == "sessionKey"
            else { return nil }
            return String(pair[pair.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        }
        let candidate: String
        if let value = named.first { candidate = value }
        else if pairs.count == 1, !text.contains("=") || text.hasPrefix("sk-ant-") { candidate = text }
        else { throw ConsoleCreditsError.invalidSession }
        // RFC 6265 cookie-octets only, so the value can't break out of the header.
        guard (16...4096).contains(candidate.utf8.count), candidate.utf8.allSatisfy({
            $0 == 0x21 || (0x23...0x2B).contains($0) || (0x2D...0x3A).contains($0)
                || (0x3C...0x5B).contains($0) || (0x5D...0x7E).contains($0)
        }) else { throw ConsoleCreditsError.invalidSession }
        value = candidate
    }

    public var cookieHeader: String { "sessionKey=\(value)" }
    public var description: String { "ConsoleSession(redacted)" }
    public var debugDescription: String { description }
}

/// Read-only GETs against platform.claude.com. Never changes billing or account state.
public struct ConsoleCreditsClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    public static let origin = URL(string: "https://platform.claude.com")!
    public static let billingPage = URL(string: "https://platform.claude.com/settings/billing")!
    private let transport: Transport

    public init(transport: @escaping Transport) { self.transport = transport }

    /// A cookie-less, cache-less session that refuses redirects, so the session key
    /// is sent only to platform.claude.com and nothing is stored on disk.
    public static func live() -> ConsoleCreditsClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        let session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
        return ConsoleCreditsClient { try await session.data(for: $0) }
    }

    /// At most this many API organizations are read per refresh.
    public static let organizationLimit = 8

    /// The balance and grants of every API organization whose billing this session
    /// can read, in listed order, each with its month-to-date spend when that answers.
    public func fetch(session: ConsoleSession, now: Date = .now) async throws -> [ConsoleCredits] {
        // The organization list doubles as the session check.
        let organizations = try ConsoleCreditsParser.organizations(try await get("/api/organizations", session, forbidden: .sessionExpired))
        guard !organizations.isEmpty else { throw ConsoleCreditsError.noAPIOrganization }
        var readable: [ConsoleCredits] = []
        for organization in organizations.prefix(Self.organizationLimit) {
            let data: Data
            do { data = try await get("/api/organizations/\(organization.id)/prepaid/credits", session, forbidden: .billingDenied) }
            catch ConsoleCreditsError.billingDenied { continue }
            var credits = try ConsoleCreditsParser.credits(data, organization: organization, now: now)
            // Spend is optional: a failed report must not discard an authenticated balance.
            do {
                let spend = try await get("/api/organizations/\(organization.id)/current_spend", session, forbidden: .billingDenied)
                credits.monthToDateSpendMinor = ConsoleCreditsParser.spend(spend)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                credits.monthToDateSpendMinor = nil
            }
            readable.append(credits)
        }
        guard !readable.isEmpty else { throw ConsoleCreditsError.billingDenied }
        return readable
    }

    private func get(_ path: String, _ session: ConsoleSession, forbidden: ConsoleCreditsError) async throws -> Data {
        var request = URLRequest(url: Self.origin.appending(path: path))
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(session.cookieHeader, forHTTPHeaderField: "Cookie")
        let data: Data, response: URLResponse
        do { (data, response) = try await transport(request) }
        catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw ConsoleCreditsError.timeout
            default: throw ConsoleCreditsError.network
            }
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ConsoleCreditsError.network }
        switch status {
        case 200: return data
        case 401: throw ConsoleCreditsError.sessionExpired
        case 403: throw Self.sessionInvalid(data) ? ConsoleCreditsError.sessionExpired : forbidden
        case 429: throw ConsoleCreditsError.rateLimited
        case 408, 504: throw ConsoleCreditsError.timeout
        case 500...599: throw ConsoleCreditsError.unavailable
        default: throw ConsoleCreditsError.http(status)
        }
    }

    /// The Console marks a rejected session `account_session_invalid` on any endpoint.
    static func sessionInvalid(_ body: Data) -> Bool {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let details = (json?["error"] as? [String: Any])?["details"] as? [String: Any]
        return details?["error_code"] as? String == "account_session_invalid"
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
