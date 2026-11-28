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
    var config = CleanupSettings()
    for key in ["model", "messages", "temperature", "max_tokens", "stream"] { config.extraBody[key] = .string("override") }
    let client = CleanupClient { request in
        #expect(request.url?.path == "/v1/openai/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
        let body = try JSONDecoder().decode([String: JSONValue].self, from: request.httpBody!)
        #expect(body["model"] == .string(CleanupSettings().model))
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
    #expect(!config.enabled && config.timeoutSeconds == 6 && config.extraBody["reasoning_effort"] == .string("none"))
    let nested = Data(#"{"nested":[null,true,2.75,{"mode":"test"}]}"#.utf8)
    let body = try JSONDecoder().decode([String: JSONValue].self, from: nested)
    #expect(try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(body)) == body)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode([String: JSONValue].self, from: Data("[]".utf8)) }
}
