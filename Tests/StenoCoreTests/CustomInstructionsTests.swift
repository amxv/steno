import Foundation
import Testing
import StenoCore

private let target = CleanupTarget(name: "Golden Goose", style: .markdown)
private let rule = "Keep every request to the agent as a request."

@Test func customInstructionsJoinTheUncachedPromptOnlyWhenWritten() {
    let plain = CleanupPrompt.destination(target: target, vocabulary: [])
    #expect(CleanupPrompt.destination(target: target, vocabulary: [], custom: "  \n ") == plain)
    #expect(!plain.contains("speaker's instructions"))

    let custom = CleanupPrompt.destination(target: target, vocabulary: ["Quorvex"], custom: "  \(rule)\n")
    #expect(custom.contains("The speaker's instructions. The speaker wrote these rules for editing all of their dictations."))
    #expect(custom.contains("the speaker's rule wins:\n\(rule)\n\nBefore replying"))
    #expect(custom.hasSuffix("using the vocabulary terms; the speaker's instructions are followed."))
    #expect(!CleanupPrompt.instructions.contains(rule))

    let long = String(repeating: "a", count: CleanupSettings.customInstructionsLimit + 50)
    let cut = CleanupPrompt.destination(target: target, vocabulary: [], custom: long)
    #expect(cut.contains(String(repeating: "a", count: CleanupSettings.customInstructionsLimit)))
    #expect(!cut.contains(String(repeating: "a", count: CleanupSettings.customInstructionsLimit + 1)))
}

@Test func customInstructionsAreSavedAndKeptAcrossModelChanges() throws {
    #expect(CleanupSettings().customInstructions.isEmpty)
    let decoder = JSONDecoder()
    let old = #"{"enabled":true,"providerID":"anthropic","model":"claude-sonnet-5-5"}"#
    #expect(try decoder.decode(CleanupSettings.self, from: Data(old.utf8)).customInstructions.isEmpty)
    var settings = CleanupSettings()
    settings.customInstructions = rule
    let decoded = try decoder.decode(CleanupSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded.customInstructions == rule)
    #expect(ModelCatalog.keylessCleanup.applied(to: settings).customInstructions == rule)
}

@Test func customInstructionsReachBothProviderFormats() async throws {
    var claude = ModelCatalog.defaultCleanup.applied(to: CleanupSettings())
    claude.customInstructions = rule
    let anthropic = CleanupClient { request in
        let body = try JSONDecoder().decode([String: JSONValue].self, from: request.httpBody!)
        guard case .array(let system)? = body["system"], system.count == 2,
              case .object(let cached) = system[0], case .object(let destination) = system[1],
              case .string(let text)? = destination["text"] else { throw ProviderError.unreadableResponse }
        // The cached prefix is unchanged; the rules travel in the destination block.
        #expect(cached["text"] == .string(CleanupPrompt.instructions))
        #expect(text.contains(rule))
        return (Data(#"{"content":[{"type":"text","text":"Send it."}],"stop_reason":"end_turn"}"#.utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    _ = try await anthropic.complete("send it", target: target, provider: .anthropic, apiKey: "sk-ant-api-test", settings: claude)

    var deepInfra = ModelCatalog.keylessCleanup.applied(to: CleanupSettings())
    deepInfra.customInstructions = rule
    let chat = CleanupClient { request in
        let body = try JSONDecoder().decode([String: JSONValue].self, from: request.httpBody!)
        guard case .array(let messages)? = body["messages"], case .object(let system) = messages[0],
              case .string(let prompt)? = system["content"] else { throw ProviderError.unreadableResponse }
        #expect(prompt.hasPrefix(CleanupPrompt.instructions) && prompt.contains(rule))
        return (Data(#"{"choices":[{"message":{"content":"Send it."}}]}"#.utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    _ = try await chat.complete("send it", target: target, provider: .deepInfra, apiKey: "test-only", settings: deepInfra)
}

@Test func developerCaptureRecordsCustomInstructionsWhenThereAreAny() {
    func record(_ custom: String) -> DeveloperCapture.Record {
        var cleanup = CleanupSettings()
        cleanup.customInstructions = custom
        return DeveloperCapture.Record(
            id: "x", createdAt: Date(), appVersion: "test", recordingSeconds: 1, silenceTrimmedSeconds: 0, uploadBytes: 1,
            targetApp: "Notes", formattingStyle: .plain, transcription: TranscriptionSettings(), answeredBy: nil,
            fallbackReason: nil, transcriptionSeconds: 0, rawTranscript: "hi", dictionaryCorrected: "hi", vocabularyTerms: 0,
            cleanup: cleanup, cleanupOutcome: "completed", cleanupSkippedReason: nil, cleanupSeconds: 0, cleaned: "Hi.",
            delivered: "Hi.", delivery: "paste_posted")
    }
    #expect(record(" ").customInstructions == nil)
    #expect(record(" \(rule) ").customInstructions == rule)
}
