import Foundation

public struct CleanupClient: Sendable {
    private let transport: ProviderTransport
    private let onUsage: (@Sendable (CleanupUsage) -> Void)?
    /// Marks the fixed instructions for Anthropic's prompt cache.
    private let promptCaching: Bool

    public init(promptCaching: Bool = true, onUsage: (@Sendable (CleanupUsage) -> Void)? = nil,
                transport: @escaping ProviderTransport) {
        self.transport = transport
        self.onUsage = onUsage
        self.promptCaching = promptCaching
    }

    public init(session: URLSession, promptCaching: Bool = true, onUsage: (@Sendable (CleanupUsage) -> Void)? = nil) {
        self.init(promptCaching: promptCaching, onUsage: onUsage) { try await session.data(for: $0) }
    }

    /// `screen` goes before the transcript. Only Claude receives the screenshot;
    /// other providers receive the screen terms alone.
    public func complete(_ transcript: String, target: CleanupTarget, vocabulary: [String] = [], screen: ScreenContext? = nil,
                         provider: Provider, apiKey: String, settings: CleanupSettings) async throws -> String {
        guard settings.timeoutSeconds > 0, settings.timeoutSeconds.isFinite else { throw ProviderError.timeout }
        let screen = (provider.kind == .anthropic ? screen : screen?.withoutImage()).flatMap { $0.isEmpty ? nil : $0 }
        let user = "<transcript>\n\(CleanupPrompt.normalize(transcript))\n</transcript>"
        let destination = CleanupPrompt.destination(target: target, vocabulary: vocabulary, screen: screen,
                                                    custom: settings.customInstructions)
        let request = provider.kind == .anthropic
            ? try messagesRequest(destination: destination, user: Self.messagesContent(user, screen: screen),
                                  maxTokens: Self.tokenLimit(transcript) * 2, provider: provider, apiKey: apiKey, settings: settings)
            : try Self.chatRequest(system: CleanupPrompt.instructions + destination,
                                   user: screen.map { CleanupPrompt.screenTerms($0.terms) + "\n" + user } ?? user,
                                   transcript: transcript, provider: provider, apiKey: apiKey, settings: settings)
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
        // A refused or cut-off reply is still billed, so log usage before checking it.
        if let usage = provider.kind == .anthropic ? Self.messagesUsage(data, settings: settings) : Self.chatUsage(data) {
            onUsage?(usage)
        }
        let text = provider.kind == .anthropic ? try Self.messagesText(data) : try Self.chatText(data)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Writes the fixed instructions into Anthropic's prompt cache without generating
    /// anything (`max_tokens: 0`), with the model's own thinking, effort and speed
    /// settings so the cleanup that follows reads the entry. Other providers: no-op.
    /// The app doesn't pre-warm: with a prefix this short, a cache hit measured no
    /// faster than a miss. `liveCleanupLatency` uses it to keep checking that.
    public func prewarm(provider: Provider, apiKey: String, settings: CleanupSettings) async throws {
        guard provider.kind == .anthropic, promptCaching else { return }
        var request = try messagesRequest(destination: nil, user: .string("warmup"), maxTokens: 0, provider: provider,
                                          apiKey: apiKey, settings: settings)
        request.timeoutInterval = max(settings.timeoutSeconds, 10)
        let data = try await providerData(for: request, apiKey: apiKey, transport: transport)
        if let usage = Self.messagesUsage(data, settings: settings) { onUsage?(usage) }
    }

    /// `GET models` with the provider's own authentication, which opens the
    /// connection at no cost. DeepInfra's reply also lists its prices.
    public static func modelsRequest(provider: Provider, apiKey: String) -> URLRequest {
        var request = URLRequest(url: provider.baseURL.appending(path: "models"))
        if provider.kind == .anthropic {
            authorizeMessages(&request, apiKey: apiKey)
        } else {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func authorizeMessages(_ request: inout URLRequest, apiKey: String) {
        if apiKey.hasPrefix("sk-ant-oat") {
            // A Console sign-in token, as `ant auth print-credentials --access-token` prints.
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        } else {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    }

    private static func tokenLimit(_ transcript: String) -> Int { max(64, transcript.utf8.count / 2 + 64) }

    /// A numeric `max_tokens` in the extra parameters raises the limit, for models
    /// whose reasoning shares it. Anything else there is ignored.
    private static func tokenFloor(_ body: [String: JSONValue]) -> Int? {
        guard case .number(let value)? = body["max_tokens"] else { return nil }
        return max(1, NSDecimalNumber(decimal: value).intValue)
    }

    private static func chatRequest(system: String, user: String, transcript: String, provider: Provider,
                                    apiKey: String, settings: CleanupSettings) throws -> URLRequest {
        var body = settings.extraBody
        let floor = tokenFloor(body) ?? 0
        body["model"] = .string(settings.model)
        body["temperature"] = .number(0)
        body["max_tokens"] = .number(Decimal(max(floor, tokenLimit(transcript))))
        body["stream"] = .bool(false)
        body["messages"] = .array([
            .object(["role": .string("system"), "content": .string(system)]),
            .object(["role": .string("user"), "content": .string(user)])
        ])
        var request = URLRequest(url: provider.baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = settings.timeoutSeconds
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// The user turn: the transcript alone, or the screenshot and screen terms before it.
    static func messagesContent(_ user: String, screen: ScreenContext?) -> JSONValue {
        guard let screen else { return .string(user) }
        var blocks: [JSONValue] = []
        if let image = screen.image {
            blocks.append(.object(["type": .string("image"), "source": .object([
                "type": .string("base64"), "media_type": .string("image/jpeg"), "data": .string(image.base64EncodedString())
            ])]))
        }
        if !screen.terms.isEmpty {
            blocks.append(.object(["type": .string("text"), "text": .string(CleanupPrompt.screenTerms(screen.terms))]))
        }
        blocks.append(.object(["type": .string("text"), "text": .string(user)]))
        return .array(blocks)
    }

    /// The Anthropic Messages API. `extraBody` carries the model's `thinking`,
    /// `output_config` and `speed` settings; its `max_tokens` is a floor, since
    /// thinking shares the limit. Sampling parameters are never sent: API version
    /// 2026-10-21 rejects them. The system prompt is two blocks, the fixed
    /// instructions with a cache breakpoint and then the destination, so the cached
    /// prefix is the same for every app and dictionary. A nil destination is a
    /// pre-warm, which sends only the cached block and `max_tokens: 0`.
    private func messagesRequest(destination: String?, user: JSONValue, maxTokens: Int, provider: Provider,
                                 apiKey: String, settings: CleanupSettings) throws -> URLRequest {
        var body = settings.extraBody
        for field in ["temperature", "top_p", "top_k"] { body.removeValue(forKey: field) }
        let floor = Self.tokenFloor(body) ?? 1024
        body["model"] = .string(settings.model)
        body["max_tokens"] = .number(Decimal(destination == nil ? 0 : max(floor, maxTokens)))
        body["stream"] = .bool(false)
        var instructions: [String: JSONValue] = ["type": .string("text"), "text": .string(CleanupPrompt.instructions)]
        if promptCaching { instructions["cache_control"] = .object(["type": .string("ephemeral")]) }
        var blocks: [JSONValue] = [.object(instructions)]
        if let destination { blocks.append(.object(["type": .string("text"), "text": .string(destination)])) }
        body["system"] = .array(blocks)
        body["messages"] = .array([.object(["role": .string("user"), "content": user])])
        var request = URLRequest(url: provider.baseURL.appending(path: "messages"))
        request.httpMethod = "POST"
        request.timeoutInterval = settings.timeoutSeconds
        Self.authorizeMessages(&request, apiKey: apiKey)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private static func chatText(_ data: Data) throws -> String {
        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String }
                let message: Message
            }
            let choices: [Choice]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let content = reply.choices.first?.message.content else { throw ProviderError.unreadableResponse }
        return content
    }

    /// Token counts and, on DeepInfra, `estimated_cost` in dollars.
    private static func chatUsage(_ data: Data) -> CleanupUsage? {
        struct Reply: Decodable {
            struct Usage: Decodable {
                let prompt_tokens: Int?
                let completion_tokens: Int?
                let estimated_cost: Double?
            }
            let usage: Usage?
        }
        guard let usage = (try? JSONDecoder().decode(Reply.self, from: data))?.usage else { return nil }
        return CleanupUsage(inputTokens: usage.prompt_tokens ?? 0, outputTokens: usage.completion_tokens ?? 0,
                            reportedCost: usage.estimated_cost, fast: false)
    }

    /// Anthropic's `usage`, with cache writes and reads counted at their own rates.
    private static func messagesUsage(_ data: Data, settings: CleanupSettings) -> CleanupUsage? {
        struct Reply: Decodable {
            struct Usage: Decodable {
                let input_tokens: Int?
                let output_tokens: Int?
                let cache_creation_input_tokens: Int?
                let cache_read_input_tokens: Int?
                let speed: String?
            }
            let usage: Usage?
        }
        guard let usage = (try? JSONDecoder().decode(Reply.self, from: data))?.usage else { return nil }
        return CleanupUsage(inputTokens: usage.input_tokens ?? 0, outputTokens: usage.output_tokens ?? 0,
                            reportedCost: nil, fast: usage.speed == "fast" || settings.extraBody["speed"] == .string("fast"),
                            cacheWriteTokens: usage.cache_creation_input_tokens ?? 0,
                            cacheReadTokens: usage.cache_read_input_tokens ?? 0)
    }

    /// Joins the text blocks and skips thinking blocks. A refusal or a reply cut off
    /// at `max_tokens` is an error, so the transcript is delivered instead.
    private static func messagesText(_ data: Data) throws -> String {
        struct Reply: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
            }
            let content: [Block]
            let stop_reason: String?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw ProviderError.unreadableResponse }
        switch reply.stop_reason {
        case "refusal": throw ProviderError.rejected("The model declined to edit this transcript.")
        case "max_tokens": throw ProviderError.rejected("The reply reached the token limit.")
        default: break
        }
        let text = reply.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        guard !text.isEmpty else { throw ProviderError.unreadableResponse }
        return text
    }
}
