import Foundation

public enum ProviderError: LocalizedError, Equatable {
    case unauthorized(String)
    case modelNotFound(String)
    case rateLimited(String)
    case serverError(String)
    case rejected(String)
    case networkFailure
    case timeout
    case unreadableResponse

    public var errorDescription: String? {
        switch self {
        case .unauthorized(let detail): "Unauthorized: \(detail)"
        case .modelNotFound(let detail): "Model not found: \(detail)"
        case .rateLimited(let detail): "Rate limited: \(detail)"
        case .serverError(let detail): "Provider unavailable: \(detail)"
        case .rejected(let detail): "Request rejected: \(detail)"
        case .networkFailure: "The provider could not be reached."
        case .timeout: "The provider request timed out."
        case .unreadableResponse: "The provider returned an unreadable response."
        }
    }

    public static func http(status: Int, body: Data, apiKey: String) -> ProviderError {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let message = (json?["error"] as? [String: Any])?["message"] as? String
            ?? json?["detail"] as? String
            ?? (json?["detail"] as? [String: Any])?["error"] as? String
        let fallback = HTTPURLResponse.localizedString(forStatusCode: status)
        let detail = message.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        let safe = apiKey.isEmpty ? detail : detail.replacingOccurrences(of: apiKey, with: "[redacted]")
        switch status {
        case 401, 403: return .unauthorized(safe)
        case 404: return .modelNotFound(safe)
        case 408, 504: return .timeout
        case 429: return .rateLimited(safe)
        case 500...599: return .serverError(safe)
        default: return .rejected(safe)
        }
    }
}
