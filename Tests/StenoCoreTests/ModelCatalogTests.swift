import Foundation
import Testing
import StenoCore

private let target = CleanupTarget(name: "Notes", style: .plain)

private func reply(_ request: URLRequest, _ json: String, status: Int = 200) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

private func body(_ request: URLRequest) throws -> [String: JSONValue] {
    try JSONDecoder().decode([String: JSONValue].self, from: request.httpBody!)
}

private func claude(_ id: String) throws -> ModelCatalog.CleanupChoice { try #require(ModelCatalog.cleanup(id: id)) }

@Test func catalogHasUniqueIdsAndRecognizesTheDefault() throws {
    #expect(Set(ModelCatalog.cleanup.map(\.id)).count == ModelCatalog.cleanup.count)
    #expect(ModelCatalog.cleanupChoice(for: CleanupSettings()) == ModelCatalog.defaultCleanup)
    #expect(ModelCatalog.defaultCleanup.provider.kind == .anthropic && ModelCatalog.keylessCleanup.provider == .deepInfra)
    #expect(ModelCatalog.transcription.first?.model == TranscriptionSettings().model)
    #expect(Set(ModelCatalog.transcription.map(\.model)) == [
        "Qwen/Qwen3-ASR-0.6B", "Qwen/Qwen3-ASR-1.7B", "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B",
        "nvidia/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b", "openai/whisper-large-v3", "openai/whisper-large-v3-turbo"
    ])
    var custom = CleanupSettings()
    custom.model = "my/model"
    #expect(ModelCatalog.cleanupChoice(for: custom) == nil)
    var disabled = CleanupSettings()
    disabled.enabled = false
    let applied = try claude("claude-haiku-5-5").applied(to: disabled)
    #expect(!applied.enabled && applied.providerID == "anthropic" && applied.timeoutSeconds == 8)
    #expect(ModelCatalog.cleanupChoice(for: applied)?.id == "claude-haiku-5-5")
}

@Test func claudeChoicesUseTheDocumentedRequestSettings() throws {
    func thinking(_ id: String) throws -> JSONValue? { try claude(id).extraBody["thinking"] }
    #expect(try thinking("claude-opus-5-6") == .object(["type": .string("adaptive")]))
    #expect(try thinking("claude-opus-5-5-fast") == .object(["type": .string("adaptive")]))
    #expect(try thinking("claude-sonnet-5-6") == .object(["type": .string("adaptive")]))
    #expect(try thinking("claude-haiku-5-5") == .object(["type": .string("disabled")]))
    for id in ["claude-opus-5-6", "claude-opus-5-5-fast", "claude-sonnet-5-6", "claude-haiku-5-5"] {
        let choice = try claude(id)
        #expect(choice.extraBody["output_config"] == .object(["effort": .string("low")]))
        #expect(choice.provider.kind == .anthropic)
        #expect(choice.extraBody["temperature"] == nil)
    }
    #expect(try claude("claude-opus-5-5-fast").extraBody["speed"] == .string("fast"))
    #expect(try claude("claude-opus-5-5-fast").model == "claude-opus-5-5")
    #expect(try claude("claude-opus-5-6").extraBody["speed"] == nil)
    #expect(try claude("claude-opus-5-6").extraBody["max_tokens"] == .number(2048))
    // Opus 5.5 is offered in fast mode only; Opus 5.6 and Sonnet 5.6 don't accept `speed`.
    #expect(ModelCatalog.cleanup.filter { $0.provider == .anthropic }.map(\.id)
            == ["claude-opus-5-6", "claude-opus-5-5-fast", "claude-sonnet-5-6", "claude-haiku-5-5"])
    #expect(try claude("claude-sonnet-5-6").extraBody["speed"] == nil)
    #expect(try claude("claude-sonnet-5-6").extraBody["max_tokens"] == .number(2048))
    #expect(ModelCatalog.defaultCleanup.id == "claude-sonnet-5-6")
}

@Test func anthropicRequestFollowsTheMessagesContract() async throws {
    var settings = try claude("claude-opus-5-5-fast").applied(to: CleanupSettings())
    settings.extraBody["temperature"] = .number(0.5)
    let client = CleanupClient { request in
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-api-test")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        let fields = try body(request)
        #expect(fields["model"] == .string("claude-opus-5-5") && fields["stream"] == .bool(false))
        #expect(fields["speed"] == .string("fast") && fields["max_tokens"] == .number(2048))
        #expect(fields["thinking"] == .object(["type": .string("adaptive")]))
        #expect(fields["temperature"] == nil && fields["top_p"] == nil)
        // The fixed instructions carry the cache breakpoint; the destination follows uncached.
        guard case .array(let system)? = fields["system"], system.count == 2,
              case .array(let messages)? = fields["messages"], messages.count == 1 else {
            Issue.record("Expected two system blocks and one user message")
            throw ProviderError.unreadableResponse
        }
        #expect(system[0] == .object(["type": .string("text"), "text": .string(CleanupPrompt.instructions),
                                      "cache_control": .object(["type": .string("ephemeral")])]))
        #expect(system[1] == .object(["type": .string("text"),
                                      "text": .string(CleanupPrompt.destination(target: target, vocabulary: []))]))
        #expect(messages[0] == .object(["role": .string("user"), "content": .string("<transcript>\nsend it\n</transcript>")]))
        return reply(request, #"{"content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"text","text":"Send it."}],"stop_reason":"end_turn"}"#)
    }
    let text = try await client.complete("send it", target: target, provider: .anthropic, apiKey: "sk-ant-api-test", settings: settings)
    #expect(text == "Send it.")
}

@Test func anthropicSignInTokensAndFailuresAreHandled() async throws {
    let settings = try claude("claude-haiku-5-5").applied(to: CleanupSettings())
    let oauth = CleanupClient { request in
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-ant-oat01-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        return reply(request, #"{"content":[{"type":"text","text":"Hi."}],"stop_reason":"end_turn"}"#)
    }
    #expect(try await oauth.complete("hi", target: target, provider: .anthropic, apiKey: "sk-ant-oat01-test", settings: settings) == "Hi.")
    for json in [#"{"content":[],"stop_reason":"refusal"}"#, #"{"content":[{"type":"text","text":"Hal"}],"stop_reason":"max_tokens"}"#,
                 #"{"content":[{"type":"thinking","thinking":""}],"stop_reason":"end_turn"}"#] {
        let client = CleanupClient { reply($0, json) }
        await #expect(throws: ProviderError.self) {
            try await client.complete("hi", target: target, provider: .anthropic, apiKey: "k", settings: settings)
        }
    }
    let billing = CleanupClient { reply($0, #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low"}}"#, status: 400) }
    await #expect(throws: ProviderError.rejected("Your credit balance is too low")) {
        try await billing.complete("hi", target: target, provider: .anthropic, apiKey: "k", settings: settings)
    }
}

@Test func numericMaxTokensRaisesTheChatCompletionsLimit() async throws {
    let settings = try #require(ModelCatalog.cleanup(id: "inkling-2-small")).applied(to: CleanupSettings())
    let client = CleanupClient { request in
        #expect(request.url?.path == "/v1/openai/chat/completions")
        let fields = try body(request)
        #expect(fields["max_tokens"] == .number(1024) && fields["temperature"] == .number(0))
        return reply(request, #"{"choices":[{"message":{"content":"Hi."}}]}"#)
    }
    #expect(try await client.complete("hi", target: target, provider: .deepInfra, apiKey: "k", settings: settings) == "Hi.")
}

@Test func providerKindDefaultsAndSurvivesEdits() throws {
    let old = try JSONDecoder().decode(Provider.self, from: Data(#"{"id":"x","name":"X","baseURL":"https://x.dev/v1"}"#.utf8))
    #expect(old.kind == .openAI)
    var settings = AppSettings()
    try settings.saveProvider(id: "anthropic", name: "Anthropic", baseURL: "https://api.anthropic.com/v1", kind: .anthropic)
    try settings.saveProvider(id: "anthropic", name: "Claude", baseURL: "https://api.anthropic.com/v1")
    #expect(settings.providers.last == Provider(id: "anthropic", name: "Claude", baseURL: Provider.anthropic.baseURL, kind: .anthropic))
    let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    #expect(saved.providers.last?.kind == .anthropic)
}

@Test func promptSplitsIntoFixedInstructionsAndDestination() {
    for style in [FormattingStyle.plain, .terminal, .markdown] {
        let target = CleanupTarget(name: "Notes", style: style)
        for vocabulary in [[], ["Quorvex"]] {
            #expect(CleanupPrompt.system(target: target, vocabulary: vocabulary)
                    == CleanupPrompt.instructions + CleanupPrompt.destination(target: target, vocabulary: vocabulary))
        }
    }
    #expect(!CleanupPrompt.instructions.contains("Destination.") && CleanupPrompt.instructions.hasSuffix("\n\n"))
}

@Test func prewarmWritesTheCacheWithTheModelsOwnSettings() async throws {
    let settings = try claude("claude-opus-5-5-fast").applied(to: CleanupSettings())
    let reported = UsageBox()
    let client = CleanupClient(onUsage: { reported.set($0) }) { request in
        let fields = try body(request)
        #expect(fields["max_tokens"] == .number(0) && fields["speed"] == .string("fast"))
        #expect(fields["thinking"] == .object(["type": .string("adaptive")]))
        #expect(fields["output_config"] == .object(["effort": .string("low")]))
        guard case .array(let system)? = fields["system"] else { throw ProviderError.unreadableResponse }
        #expect(system.count == 1)
        return reply(request, #"{"content":[],"stop_reason":"max_tokens","usage":{"input_tokens":3,"output_tokens":0,"cache_creation_input_tokens":2052,"cache_read_input_tokens":0,"speed":"fast"}}"#)
    }
    try await client.prewarm(provider: .anthropic, apiKey: "k", settings: settings)
    #expect(reported.value == CleanupUsage(inputTokens: 3, outputTokens: 0, reportedCost: nil, fast: true, cacheWriteTokens: 2052))
    let deepInfra = CleanupClient { _ in Issue.record("No request for other providers"); throw ProviderError.networkFailure }
    try await deepInfra.prewarm(provider: .deepInfra, apiKey: "k", settings: CleanupSettings())
    let uncached = CleanupClient(promptCaching: false) { _ in Issue.record("No pre-warm without caching"); throw ProviderError.networkFailure }
    try await uncached.prewarm(provider: .anthropic, apiKey: "k", settings: settings)
}

@Test func cleanupReportsUsageEvenForRejectedReplies() async throws {
    let reported = UsageBox()
    let chat = CleanupClient(onUsage: { reported.set($0) }) {
        reply($0, #"{"choices":[{"message":{"content":"Hi."}}],"usage":{"prompt_tokens":900,"completion_tokens":5,"estimated_cost":0.0001}}"#)
    }
    _ = try await chat.complete("hi", target: target, provider: .deepInfra, apiKey: "k", settings: CleanupSettings())
    #expect(reported.value == CleanupUsage(inputTokens: 900, outputTokens: 5, reportedCost: 0.0001, fast: false))
    let refused = CleanupClient(onUsage: { reported.set($0) }) {
        reply($0, #"{"content":[],"stop_reason":"refusal","usage":{"input_tokens":40,"output_tokens":2,"cache_read_input_tokens":2052}}"#)
    }
    let settings = try claude("claude-sonnet-5-6").applied(to: CleanupSettings())
    await #expect(throws: ProviderError.self) {
        try await refused.complete("hi", target: target, provider: .anthropic, apiKey: "k", settings: settings)
    }
    #expect(reported.value == CleanupUsage(inputTokens: 40, outputTokens: 2, reportedCost: nil, fast: false, cacheReadTokens: 2052))
}

private final class UsageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: CleanupUsage?
    var value: CleanupUsage? { lock.withLock { stored } }
    func set(_ usage: CleanupUsage) { lock.withLock { stored = usage } }
}
