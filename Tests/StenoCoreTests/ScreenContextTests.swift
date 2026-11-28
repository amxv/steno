import Foundation
import Testing
import StenoCore

private let target = CleanupTarget(name: "Golden Goose", style: .markdown)
private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])

private func reply(_ request: URLRequest, _ json: String) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
}

private func body(_ request: URLRequest) throws -> [String: JSONValue] {
    try JSONDecoder().decode([String: JSONValue].self, from: request.httpBody!)
}

private func systemText(_ body: [String: JSONValue]) -> String {
    guard case .array(let blocks)? = body["system"] else { return "" }
    return blocks.compactMap { block -> String? in
        guard case .object(let fields) = block, case .string(let text)? = fields["text"] else { return nil }
        return text
    }.joined()
}

@Test func screenTermsKeepNamesAndIdentifiersMostFrequentFirst() {
    let lines = [
        "Premier Caterpillar gg/fidelius-0-4-2 +6-6",
        "rerun check:all after tauri:build on NoMac",
        "The Roboflow results say Haiku 5.5 was slower than Sonnet 5.5",
        "Roboflow and MMMU-Pro, see playground.roboflow.com",
        "commit 7fe49f660 by a@ashray.xyz; it doesn't matter",
        "Use the crucible-reviewer skill. Open Settings.",
        "the claude_oauth test and the planName field"
    ]
    let unknown: Set<String> = ["Roboflow", "NoMac", "doesn"]
    let terms = ScreenTerms.extract(lines, unknown: unknown)
    for expected in ["Premier Caterpillar", "check:all", "tauri:build", "NoMac", "Roboflow", "Haiku 5.5", "Sonnet 5.5",
                     "MMMU-Pro", "playground.roboflow.com", "crucible-reviewer", "claude_oauth", "planName", "fidelius-0-4-2"] {
        #expect(terms.contains(expected), "missing \(expected) in \(terms)")
    }
    // Hashes, email domains, contractions, plain words and interface openers stay out.
    for unexpected in ["7fe49f660", "ashray.xyz", "doesn", "doesn't", "matter", "Use the", "Open Settings", "Settings"] {
        #expect(!terms.contains(unexpected), "unexpected \(unexpected) in \(terms)")
    }
    #expect(terms.first == "Roboflow")
}

@Test func screenTermsRespectTheirLimitsAndIgnoreCase() {
    let lines = (0..<400).map { "item_\($0) Item_\($0)" }
    let terms = ScreenTerms.extract(lines, unknown: [])
    #expect(terms.count == ScreenTerms.maxTerms)
    #expect(Set(terms.map { $0.lowercased() }).count == terms.count)
    let short = ScreenTerms.extract(lines, unknown: [], limit: 500, characters: 100)
    #expect(short.joined(separator: ", ").count <= 100 && !short.isEmpty)
}

@Test func plainWordsAreUniqueLettersOnlyAndSkipHandles() {
    let words = ScreenTerms.plainWords(["Roboflow beat the baseline, the Roboflow way", "mail me@example.com about v2 and x_y", "ok"])
    #expect(words == ["Roboflow", "beat", "the", "baseline", "way", "mail", "about", "and"])
}

@Test func promptAddsTheScreenRuleOnlyWithScreenContext() {
    let plain = CleanupPrompt.destination(target: target, vocabulary: ["Quorvex"])
    #expect(plain == CleanupPrompt.destination(target: target, vocabulary: ["Quorvex"], screen: nil))
    #expect(plain == CleanupPrompt.destination(target: target, vocabulary: ["Quorvex"], screen: ScreenContext(processID: 1)))
    #expect(!plain.contains("Screen context"))

    let both = CleanupPrompt.destination(target: target, vocabulary: [], screen: ScreenContext(processID: 1, image: jpeg, terms: ["NoMac"]))
    #expect(both.contains("a screenshot of the window the text will be pasted into, then the names and terms"))
    #expect(both.contains("never swap in a different name from the screen"))
    #expect(both.contains("Screen context.") && both.hasSuffix("every name is spelled the same way each time."))

    let image = CleanupPrompt.destination(target: target, vocabulary: [], screen: ScreenContext(processID: 1, image: jpeg))
    #expect(image.contains("holds a screenshot of the window the text will be pasted into.") && !image.contains("<screen_terms>"))

    let terms = CleanupPrompt.system(target: target, vocabulary: [], screen: ScreenContext(processID: 1, terms: ["NoMac"]))
    #expect(terms.contains("inside <screen_terms> tags") && !terms.contains("screenshot"))
    #expect(CleanupPrompt.screenTerms(["NoMac", "check:all"]) == "<screen_terms>\nNoMac, check:all\n</screen_terms>")
}

@Test func claudeReceivesTheScreenshotAndTermsBeforeTheTranscript() async throws {
    let settings = ModelCatalog.defaultCleanup.applied(to: CleanupSettings())
    let screen = ScreenContext(processID: 1, image: jpeg, imageWidth: 2, imageHeight: 1, terms: ["NoMac", "check:all"])
    let client = CleanupClient { request in
        let fields = try body(request)
        #expect(systemText(fields).contains("then the names and terms in that window spelled exactly"))
        guard case .array(let messages)? = fields["messages"], case .object(let user) = messages[0],
              case .array(let content)? = user["content"], content.count == 3 else {
            Issue.record("Expected image, terms and transcript blocks")
            throw ProviderError.unreadableResponse
        }
        #expect(content[0] == .object(["type": .string("image"), "source": .object([
            "type": .string("base64"), "media_type": .string("image/jpeg"), "data": .string(jpeg.base64EncodedString())
        ])]))
        #expect(content[1] == .object(["type": .string("text"), "text": .string("<screen_terms>\nNoMac, check:all\n</screen_terms>")]))
        #expect(content[2] == .object(["type": .string("text"), "text": .string("<transcript>\nrun it on no mac\n</transcript>")]))
        // The cached instructions block is the same with or without screen context.
        guard case .array(let system)? = fields["system"], case .object(let first) = system[0] else { throw ProviderError.unreadableResponse }
        #expect(first["text"] == .string(CleanupPrompt.instructions) && first["cache_control"] != nil)
        return reply(request, #"{"content":[{"type":"text","text":"Run it on NoMac."}],"stop_reason":"end_turn"}"#)
    }
    let text = try await client.complete("run it on no mac", target: target, screen: screen, provider: .anthropic,
                                         apiKey: "sk-ant-api-test", settings: settings)
    #expect(text == "Run it on NoMac.")
}

@Test func otherProvidersGetTermsWithoutTheScreenshot() async throws {
    let settings = ModelCatalog.keylessCleanup.applied(to: CleanupSettings())
    let screen = ScreenContext(processID: 1, image: jpeg, imageWidth: 2, imageHeight: 1, terms: ["NoMac"])
    let client = CleanupClient { request in
        let fields = try body(request)
        guard case .array(let messages)? = fields["messages"], messages.count == 2,
              case .object(let system) = messages[0], case .string(let prompt)? = system["content"] else {
            throw ProviderError.unreadableResponse
        }
        #expect(prompt.contains("inside <screen_terms> tags") && !prompt.contains("screenshot"))
        #expect(messages[1] == .object(["role": .string("user"),
                                        "content": .string("<screen_terms>\nNoMac\n</screen_terms>\n<transcript>\nrun it on no mac\n</transcript>")]))
        return reply(request, #"{"choices":[{"message":{"content":"Run it on NoMac."}}]}"#)
    }
    _ = try await client.complete("run it on no mac", target: target, screen: screen, provider: .deepInfra,
                                  apiKey: "test-only", settings: settings)
    // An image alone is nothing a text model can read: the request is the plain one.
    let imageOnly = CleanupClient { request in
        guard case .array(let messages)? = try body(request)["messages"], case .object(let system) = messages[0],
              case .string(let prompt)? = system["content"] else { throw ProviderError.unreadableResponse }
        #expect(!prompt.contains("Screen context"))
        #expect(messages[1] == .object(["role": .string("user"), "content": .string("<transcript>\nsend it\n</transcript>")]))
        return reply(request, #"{"choices":[{"message":{"content":"Send it."}}]}"#)
    }
    _ = try await imageOnly.complete("send it", target: target, screen: ScreenContext(processID: 1, image: jpeg),
                                     provider: .deepInfra, apiKey: "test-only", settings: settings)
}

@Test func withoutScreenContextTheRequestIsUnchanged() async throws {
    let settings = ModelCatalog.defaultCleanup.applied(to: CleanupSettings())
    for screen in [nil, ScreenContext(processID: 1)] {
        let client = CleanupClient { request in
            let fields = try body(request)
            #expect(!systemText(fields).contains("Screen context"))
            guard case .array(let messages)? = fields["messages"] else { throw ProviderError.unreadableResponse }
            #expect(messages == [.object(["role": .string("user"), "content": .string("<transcript>\nsend it\n</transcript>")])])
            return reply(request, #"{"content":[{"type":"text","text":"Send it."}],"stop_reason":"end_turn"}"#)
        }
        _ = try await client.complete("send it", target: target, screen: screen, provider: .anthropic,
                                      apiKey: "sk-ant-api-test", settings: settings)
    }
}

@Test func guardRejectsARepliedScreenTermsBlock() {
    #expect(!CleanupGuard.accepts("<screen_terms>\nNoMac\n</screen_terms>", for: "run it on no mac"))
    #expect(!CleanupGuard.accepts("Run it on NoMac.</SCREEN_TERMS>", for: "run it on no mac"))
    #expect(CleanupGuard.accepts("Run it on NoMac.", for: "run it on no mac"))
}

@Test func screenContextIsOnByDefaultAndSurvivesOlderFiles() throws {
    #expect(CleanupSettings().screenContext)
    let decoder = JSONDecoder()
    let old = #"{"cleanup":{"enabled":true,"providerID":"anthropic","model":"claude-sonnet-5-5"}}"#
    #expect(try decoder.decode(AppSettings.self, from: Data(old.utf8)).cleanup.screenContext)
    var off = CleanupSettings()
    off.screenContext = false
    let encoded = try JSONEncoder().encode(off)
    #expect(String(decoding: encoded, as: UTF8.self).contains(#""screenContext":false"#))
    #expect(try decoder.decode(CleanupSettings.self, from: encoded).screenContext == false)
    // Picking another model keeps the switch.
    #expect(ModelCatalog.keylessCleanup.applied(to: off).screenContext == false)
    // The one-time move off the retired default keeps it too.
    let retired = #"{"providerID":"deepinfra","model":"nvidia/NVIDIA-Nemotron-3.5-Lightning","extraBody":{"reasoning_effort":"none"},"screenContext":false}"#
    let moved = try decoder.decode(CleanupSettings.self, from: Data(retired.utf8))
    #expect(moved.model == ModelCatalog.defaultCleanup.model && moved.screenContext == false)
}

@Test func emptyScreenContextHasNothingToSend() {
    #expect(ScreenContext(processID: 1).isEmpty)
    #expect(!ScreenContext(processID: 1, terms: ["NoMac"]).isEmpty)
    let full = ScreenContext(processID: 7, image: jpeg, imageWidth: 2, imageHeight: 1, terms: ["NoMac"])
    #expect(full.withoutImage() == ScreenContext(processID: 7, terms: ["NoMac"]))
}
