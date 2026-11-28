import Foundation

public struct CleanupClient: Sendable {
    private let transport: ProviderTransport
    public init(transport: @escaping ProviderTransport) { self.transport = transport }
    public init(session: URLSession) { self.init { try await session.data(for: $0) } }

    public func complete(_ transcript: String, target: CleanupTarget, vocabulary: [String] = [],
                         provider: Provider, apiKey: String, settings: CleanupSettings) async throws -> String {
        var body = settings.extraBody
        body["model"] = .string(settings.model)
        body["temperature"] = .number(0)
        body["max_tokens"] = .number(Decimal(max(64, transcript.utf8.count / 2 + 64)))
        body["stream"] = .bool(false)
        body["messages"] = .array([
            .object(["role": .string("system"), "content": .string(CleanupPrompt.system(target: target, vocabulary: vocabulary))]),
            .object(["role": .string("user"), "content": .string("<transcript>\n\(CleanupPrompt.normalize(transcript))\n</transcript>")])
        ])
        guard settings.timeoutSeconds > 0, settings.timeoutSeconds.isFinite else { throw ProviderError.timeout }
        var request = URLRequest(url: provider.baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = settings.timeoutSeconds
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let data = try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { [request] in try await providerData(for: request, apiKey: apiKey, transport: transport) }
            group.addTask {
                try await Task.sleep(for: .seconds(settings.timeoutSeconds))
                throw ProviderError.timeout
            }
            defer { group.cancelAll() }
            guard let data = try await group.next() else { throw CancellationError() }
            return data
        }
        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String }
                let message: Message
            }
            let choices: [Choice]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let content = reply.choices.first?.message.content else { throw ProviderError.unreadableResponse }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
