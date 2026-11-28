import Foundation
import Network

public enum ProviderSettingsError: LocalizedError, Equatable {
    case emptyName, invalidBaseURL, inUse([String]), busy

    public var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a provider name."
        case .invalidBaseURL: "Enter an HTTPS base URL, or use HTTP with localhost or a loopback address. Omit credentials, query and fragment."
        case .inUse(let roles): "This provider is selected for \(roles.joined(separator: ", ")). Choose another provider for those roles before deleting it."
        case .busy: "A provider change is being saved. Try again after it finishes."
        }
    }
}

extension Provider {
    public static func validatedBaseURL(_ input: String) throws -> URL {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value, encodingInvalidCharacters: false),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { throw ProviderSettingsError.invalidBaseURL }
        switch parts.scheme?.lowercased() {
        case "https": return url
        case "http":
            if ["localhost", "localhost."].contains(host.lowercased()) { return url }
            if IPv4Address(host)?.rawValue.first == 127 { return url }
            let literal = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            if let address = IPv6Address(literal), address == .loopback { return url }
            fallthrough
        default: throw ProviderSettingsError.invalidBaseURL
        }
    }
}

extension AppSettings {
    /// Adds or updates a provider. An existing provider keeps its kind; a new one is
    /// `kind`, OpenAI-compatible by default.
    public mutating func saveProvider(id: String, name: String, baseURL: String, kind: ProviderKind = .openAI) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProviderSettingsError.emptyName }
        let kind = providers.first { $0.id == id }?.kind ?? kind
        let provider = Provider(id: id, name: trimmed, baseURL: try Provider.validatedBaseURL(baseURL), kind: kind)
        if let index = providers.firstIndex(where: { $0.id == id }) {
            providers[index] = provider
        } else {
            providers.append(provider)
        }
    }

    public mutating func removeProvider(id: String) throws {
        guard providers.contains(where: { $0.id == id }) else { throw SettingsError.unknownProvider }
        var roles = [String]()
        if transcription.providerID == id { roles.append("transcription") }
        if transcription.fallback?.providerID == id { roles.append("fallback transcription") }
        if cleanup.providerID == id { roles.append("cleanup") }
        guard roles.isEmpty else { throw ProviderSettingsError.inUse(roles) }
        providers.removeAll { $0.id == id }
    }
}

extension SettingsStore {
    /// Remove the credential first so a Keychain failure leaves the provider intact.
    public func deleteProvider(id: String, settings: AppSettings, secrets: any SecretStore) async throws -> AppSettings {
        var next = settings
        try next.removeProvider(id: id)
        let key = try await secrets.key(for: id)
        try await secrets.setKey(nil, for: id)
        do {
            // Applied to the saved file, so a change another process saved is kept.
            return try update { try $0.removeProvider(id: id) }
        } catch {
            if let key { try await secrets.setKey(key, for: id) }
            throw error
        }
    }
}
