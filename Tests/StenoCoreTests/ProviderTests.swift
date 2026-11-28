import Foundation
import Testing
@testable import StenoCore

private func client(status: Int, json: String, inspect: @escaping @Sendable (URLRequest) -> Void = { _ in }) -> TranscriptionClient {
    TranscriptionClient { request in
        inspect(request)
        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status,
                                                httpVersion: nil, headerFields: nil)!)
    }
}

private func sample(_ client: TranscriptionClient, language: String = "en") async throws -> String {
    try await client.transcribe(audio: Data([1, 2, 3]), provider: .deepInfra, apiKey: "test-only",
                                model: "example-model", language: language)
}

@Test func sendsM4AAndTrimsText() async throws {
    let stub = client(status: 200, json: #"{"text":" hello "}"#) { request in
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        let boundary = request.value(forHTTPHeaderField: "Content-Type")!.components(separatedBy: "boundary=")[1]
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.deepinfra.com/v1/openai/audio/transcriptions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
        #expect(body.contains("name=\"file\"; filename=\"dictation.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n\u{1}\u{2}\u{3}\r\n"))
        #expect(body.contains("name=\"model\"\r\n\r\nexample-model\r\n"))
        #expect(body.contains("name=\"language\"\r\n\r\nen\r\n"))
        #expect(body.contains("name=\"response_format\"\r\n\r\njson\r\n"))
        #expect(body.hasSuffix("--\(boundary)--\r\n"))
        #expect(!body.contains("prompt") && !body.contains("instruction"))
    }
    #expect(try await sample(stub) == "hello")
}

@Test func omitsEmptyLanguage() async throws {
    _ = try await sample(client(status: 200, json: #"{"text":""}"#) { request in
        #expect(!String(decoding: request.httpBody!, as: UTF8.self).contains("name=\"language\""))
    }, language: "")
}

@Test func classifiesProviderReplies() async throws {
    let cases: [(Int, String, ProviderError)] = [
        (404, #"{"error":{"message":"No such model"}}"#, .modelNotFound("No such model")),
        (401, #"{"detail":"Wrong key: test-only"}"#, .unauthorized("Wrong key: [redacted]")),
        (403, #"{"detail":{"error":"Missing scope"}}"#, .unauthorized("Missing scope")),
        (429, #"{"detail":"Too busy"}"#, .rateLimited("Too busy")),
        (500, #"{"detail":"Try later"}"#, .serverError("Try later")),
        (504, "", .timeout),
        (200, "{}", .unreadableResponse)
    ]
    for (status, json, expected) in cases {
        await #expect(throws: expected) { try await sample(client(status: status, json: json)) }
    }
    await #expect(throws: ProviderError.timeout) {
        try await sample(TranscriptionClient { _ in throw URLError(.timedOut) })
    }
    await #expect(throws: ProviderError.networkFailure) {
        try await sample(TranscriptionClient { _ in throw URLError(.notConnectedToInternet) })
    }
}

@Test func sessionsAreReusedPerProvider() async {
    let sessions = ProviderSessions()
    let first = await sessions.session(for: "one")
    #expect(await sessions.session(for: "one") === first)
    #expect(await sessions.session(for: "two") !== first)
}
