import Foundation
import Testing
import StenoCore

private let target = CleanupTarget(name: "Golden Goose", style: .markdown)
private let input = "um send the report tomorrow"

private func run(_ client: CleanupClient, config: CleanupSettings = .init()) async throws -> CleanupResult {
    try await CleanupGuard.run(input: input) {
        try await client.complete(input, target: target, provider: .deepInfra, apiKey: "test-only", settings: config)
    }
}

private func response(_ request: URLRequest, _ status: Int, _ json: String) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

@Test func sendsCleanupContractAndProtectsReservedFields() async throws {
    var config = try #require(ModelCatalog.cleanup(id: "nemotron-3.5-lightning")).applied(to: CleanupSettings())
    let model = config.model
    for key in ["model", "messages", "temperature", "max_tokens", "stream"] { config.extraBody[key] = .string("override") }
    let client = CleanupClient { request in
        #expect(request.url?.path == "/v1/openai/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
        let body = try JSONDecoder().decode([String: JSONValue].self, from: request.httpBody!)
        #expect(body["model"] == .string(model))
        #expect(body["reasoning_effort"] == .string("none"))
        #expect(body["temperature"] == .number(0))
        #expect(body["stream"] == .bool(false))
        #expect(body["max_tokens"] == .number(Decimal(input.utf8.count / 2 + 64)))
        guard case let .array(messages)? = body["messages"], messages.count == 2,
              case let .object(system) = messages[0], case let .string(prompt)? = system["content"]
        else { Issue.record("Expected a system and user message"); throw ProviderError.unreadableResponse }
        #expect(system["role"] == .string("system"))
        #expect(prompt.contains("Golden Goose, a chat app."))
        #expect(messages[1] == .object(["role": .string("user"), "content": .string("<transcript>\n\(input)\n</transcript>")]))
        return response(request, 200, #"{"choices":[{"message":{"content":" Send the report tomorrow. "}}]}"#)
    }
    let result = try await run(client, config: config)
    #expect(result.text == "Send the report tomorrow." && result.skippedReason == nil)
}

@Test func guardRejectsBadOutputWithoutChangingAcceptedText() {
    let long = Array(repeating: "word", count: 40).joined(separator: " ")
    for bad in ["", "   ", "<transcript>Hi", "Hi</TRANSCRIPT>", String(repeating: "x", count: 90)] {
        #expect(!CleanupGuard.accepts(bad, for: "hi"))
    }
    #expect(!CleanupGuard.accepts(Array(repeating: "word", count: 23).joined(separator: " "), for: long))
    #expect(CleanupGuard.accepts(Array(repeating: "word", count: 24).joined(separator: " "), for: long))
    #expect(CleanupGuard.accepts("Please open the file.", for: "um please open the file"))
}

@Test func fallbackDeliversInputOnErrorDeadlineOrRejectedOutput() async throws {
    let badModel = CleanupClient { response($0, 404, #"{"error":{"message":"invalid model"}}"#) }
    let badOutput = CleanupClient { response($0, 200, #"{"choices":[{"message":{"content":"<transcript>"}}]}"#) }
    let slow = CleanupClient { request in
        try await Task.sleep(for: .seconds(5))
        return response(request, 200, "{}")
    }
    for client in [badModel, badOutput, slow] {
        var config = CleanupSettings()
        config.timeoutSeconds = 0.05
        let result = try await run(client, config: config)
        #expect(result.text == input)
        #expect(result.skippedReason != nil)
    }
}

@Test func styleAndSettingsDefaults() throws {
    #expect(FormattingStyle(bundleID: "com.goldengoosedev.goldengoose") == .markdown)
    #expect(FormattingStyle(bundleID: "com.apple.Terminal") == .terminal)
    #expect(FormattingStyle(bundleID: "company.thebrowser.dia") == .plain)
    #expect(FormattingStyle(bundleID: nil) == .plain)
    let config = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"cleanup":{"enabled":false}}"#.utf8)).cleanup
    var disabled = CleanupSettings()
    disabled.enabled = false
    #expect(config == disabled && ModelCatalog.cleanupChoice(for: config) == ModelCatalog.defaultCleanup)
    let nested = Data(#"{"nested":[null,true,2.75,{"mode":"test"}]}"#.utf8)
    let body = try JSONDecoder().decode([String: JSONValue].self, from: nested)
    #expect(try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(body)) == body)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode([String: JSONValue].self, from: Data("[]".utf8)) }
}

@Test func normalizesSpeechPauseMarksBeforeCleanup() {
    #expect(CleanupPrompt.normalize("Well  we shipped it.  Um...  we...  never  tested it…") == "Well we shipped it. Um we never tested it")
    #expect(CleanupPrompt.normalize("version 3.5 and v1.2.3") == "version 3.5 and v1.2.3")
    let prompt = CleanupPrompt.system(target: .init(name: "Notes", style: .plain), vocabulary: ["Papertrail"])
    #expect(prompt.contains("Notes. Plain text only") && prompt.hasSuffix("using the vocabulary terms."))
    #expect(prompt.contains("- Papertrail"))
}

@Test func longTranscriptsCleanInSentenceAlignedParallelChunks() async throws {
    let sentence = "the quick brown fox jumps over the lazy dog again and again today."
    let long = Array(repeating: sentence, count: 20).joined(separator: "  ")
    let seen = Seen()
    let result = try await CleanupRunner.run(long) { chunk in
        await seen.add(chunk)
        return chunk.uppercased()
    }
    let chunks = await seen.chunks
    #expect(chunks.count == 3 && chunks.allSatisfy { $0.hasSuffix(".") })
    #expect(result.outcome == .completed && result.text == CleanupPrompt.normalize(long).uppercased())

    let short = try await CleanupRunner.run("um hi there") { _ in "Hi there." }
    #expect(short.text == "Hi there." && short.outcome == .completed)
    let unpunctuated = Array(repeating: "word", count: 200).joined(separator: " ")
    let whole = Seen()
    _ = try await CleanupRunner.run(unpunctuated) { chunk in await whole.add(chunk); return chunk }
    #expect(await whole.chunks.count == 1)
}

@Test func chunkFailuresFallBackPerChunkOrToTheOriginalText() async throws {
    let long = Array(repeating: "the quick brown fox jumps over the lazy dog again and again today.", count: 20).joined(separator: "  ")
    let calls = Seen()
    let partial = try await CleanupRunner.run(long) { chunk in
        await calls.add(chunk)
        return await calls.chunks.count == 1 ? "<transcript>" : chunk.uppercased()
    }
    #expect(partial.outcome == .guardRejected && partial.skippedReason != nil)
    #expect(partial.text.contains("the quick") && partial.text.contains("THE QUICK"))
    let failed = try await CleanupRunner.run(long) { _ in throw ProviderError.timeout }
    #expect(failed.outcome == .timeout && failed.text == long)
}

private actor Seen {
    var chunks: [String] = []
    func add(_ chunk: String) { chunks.append(chunk) }
}
