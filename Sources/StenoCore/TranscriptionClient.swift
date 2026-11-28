import Foundation

public typealias ProviderTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public actor ProviderSessions {
    private struct Cached {
        let url: URL?
        let key: String?
        let session: URLSession
    }
    private var sessions = [String: Cached]()
    public init() {}

    public func session(for providerID: String, baseURL: URL? = nil, apiKey: String? = nil) -> URLSession {
        if let cached = sessions[providerID] {
            if cached.url == baseURL && cached.key == apiKey { return cached.session }
            cached.session.finishTasksAndInvalidate()
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        sessions[providerID] = Cached(url: baseURL, key: apiKey, session: session)
        return session
    }

    public func remove(providerID: String) {
        sessions.removeValue(forKey: providerID)?.session.finishTasksAndInvalidate()
    }
}

public struct TranscriptionClient: Sendable {
    private let transport: ProviderTransport

    public init(transport: @escaping ProviderTransport) {
        self.transport = transport
    }

    public init(session: URLSession) {
        self.init { try await session.data(for: $0) }
    }

    public func transcribe(audio: Data, provider: Provider, apiKey: String, model: String,
                           language: String) async throws -> String {
        let boundary = "steno-\(UUID().uuidString)"
        var request = URLRequest(url: provider.baseURL.appending(path: "audio/transcriptions"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func append(_ string: String) { body.append(contentsOf: string.utf8) }
        func field(_ name: String, _ value: String) {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        field("model", model)
        field("response_format", "json")
        if !language.isEmpty { field("language", language) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"dictation.m4a\"\r\n")
        append("Content-Type: audio/mp4\r\n\r\n")
        body.append(audio)
        append("\r\n--\(boundary)--\r\n")
        request.httpBody = body

        let data = try await providerData(for: request, apiKey: apiKey, transport: transport)
        struct Transcript: Decodable { let text: String }
        guard let reply = try? JSONDecoder().decode(Transcript.self, from: data) else {
            throw ProviderError.unreadableResponse
        }
        return reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

func providerData(for request: URLRequest, apiKey: String, transport: ProviderTransport) async throws -> Data {
    let result: (Data, URLResponse)
    do { result = try await transport(request) }
    catch {
        if Task.isCancelled { throw CancellationError() }
        if (error as? URLError)?.code == .timedOut { throw ProviderError.timeout }
        throw ProviderError.networkFailure
    }
    guard let response = result.1 as? HTTPURLResponse else { throw ProviderError.unreadableResponse }
    guard (200..<300).contains(response.statusCode) else {
        throw ProviderError.http(status: response.statusCode, body: result.0, apiKey: apiKey)
    }
    return result.0
}
