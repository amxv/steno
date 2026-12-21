import Foundation
import Testing
import StenoCore

@Test func missingFieldsLoadDefaultsAndChangesPersist() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SettingsStore(file: dir.appending(path: "settings.json"))
    #expect(try store.load() == AppSettings())
    try Data(#"{"schemaVersion":1,"providers":[{}]}"#.utf8).write(to: store.file)
    #expect(try store.load() == AppSettings())
    try Data(#"{"transcription":{"language":""}}"#.utf8).write(to: store.file)
    var settings = try store.load()
    #expect(settings.transcription.model == TranscriptionSettings.knownModels[0])
    #expect(settings.transcription.language.isEmpty)
    settings.transcription.model = "my/model"
    try store.save(settings)
    #expect(try store.load() == settings)
}

@Test func newSchemaSurvivesLoadAndStaleSave() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SettingsStore(file: file)
    let original = try store.load()
    let future = Data(#"{"schemaVersion":2,"transcription":"new format"}"#.utf8)
    try future.write(to: file)
    #expect(throws: SettingsError.self) { try store.load() }
    #expect(throws: SettingsError.self) { try store.save(original) }
    #expect(try Data(contentsOf: file) == future)
}

@Test func fallbackDistinguishesOlderFilesFromExplicitlyDisabled() throws {
    let decoder = JSONDecoder()
    let old = try decoder.decode(TranscriptionSettings.self, from: Data("{}".utf8))
    #expect(old.fallback == TranscriptionSettings.defaultFallback && old.hedgeDelaySeconds == 3)
    let disabled = try decoder.decode(TranscriptionSettings.self, from: Data(#"{"fallback":null}"#.utf8))
    #expect(disabled.fallback == nil)
    let saved = try JSONEncoder().encode(disabled)
    #expect(try decoder.decode(TranscriptionSettings.self, from: saved) == disabled)
}

@Test func retiredDefaultTranscriptionModelMovesToTheNewDefaultOnce() throws {
    let decoder = JSONDecoder()
    func load(_ json: String) throws -> TranscriptionSettings { try decoder.decode(TranscriptionSettings.self, from: Data(json.utf8)) }
    #expect(TranscriptionSettings().model == "nvidia/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B")
    #expect(TranscriptionSettings().fallback?.model == "openai/whisper-large-v3-turbo")
    // A file from before the change still holds the old default.
    let old = try load(#"{"providerID":"deepinfra","model":"Qwen/Qwen3-ASR-1.7B","language":"en"}"#)
    #expect(old.model == TranscriptionSettings.defaultModel && old.fallback == TranscriptionSettings.defaultFallback)
    // A model picked by hand, or the old default on another provider, is kept.
    #expect(try load(#"{"model":"Qwen/Qwen3-ASR-0.6B"}"#).model == "Qwen/Qwen3-ASR-0.6B")
    #expect(try load(#"{"providerID":"mine","model":"Qwen/Qwen3-ASR-1.7B"}"#).model == "Qwen/Qwen3-ASR-1.7B")
    // Choosing the old default again after the change survives a round trip.
    var chosen = TranscriptionSettings()
    chosen.model = "Qwen/Qwen3-ASR-1.7B"
    #expect(try decoder.decode(TranscriptionSettings.self, from: JSONEncoder().encode(chosen)).model == "Qwen/Qwen3-ASR-1.7B")
}

@Test func retiredDefaultCleanupModelMovesToClaudeAndBringsItsProvider() throws {
    let decoder = JSONDecoder()
    // The user's file before this change: no cleanup block, DeepInfra only.
    let fresh = try decoder.decode(AppSettings.self, from: Data(#"{"schemaVersion":1,"providers":[{"id":"deepinfra"}]}"#.utf8))
    #expect(ModelCatalog.cleanupChoice(for: fresh.cleanup) == ModelCatalog.defaultCleanup)
    #expect(fresh.providers.map(\.id) == ["deepinfra", "anthropic"] && fresh.providers[1].kind == .anthropic)
    // A saved block that still holds the old default moves too, keeping the switch.
    let old = #"{"providers":[{"id":"deepinfra"}],"cleanup":{"enabled":false,"providerID":"deepinfra","model":"nvidia/NVIDIA-Nemotron-3.5-Lightning","extraBody":{"reasoning_effort":"none"},"timeoutSeconds":6}}"#
    let moved = try decoder.decode(AppSettings.self, from: Data(old.utf8))
    #expect(ModelCatalog.cleanupChoice(for: moved.cleanup) == ModelCatalog.defaultCleanup && !moved.cleanup.enabled)
    // A model picked by hand stays, and so does Nemotron picked again after the change.
    let picked = #"{"cleanup":{"providerID":"deepinfra","model":"zai-org/GLM-5.3-Flash","extraBody":{"reasoning_effort":"none"}}}"#
    #expect(try decoder.decode(AppSettings.self, from: Data(picked.utf8)).cleanup.model == "zai-org/GLM-5.3-Flash")
    let nemotron = try #require(ModelCatalog.cleanup(id: "nemotron-3.5-lightning")).applied(to: CleanupSettings())
    let saved = try decoder.decode(CleanupSettings.self, from: JSONEncoder().encode(nemotron))
    #expect(saved == nemotron)
}

@Test func replacedClaudeModelsMoveToTheirSuccessorsOnce() throws {
    func load(_ json: String) throws -> CleanupSettings { try JSONDecoder().decode(CleanupSettings.self, from: Data(json.utf8)) }
    func saved(_ model: String, _ extra: String, provider: String = "anthropic") -> String {
        #"{"enabled":false,"providerID":"\#(provider)","model":"\#(model)","extraBody":\#(extra),"timeoutSeconds":9,"screenContext":false,"customInstructions":"Keep it short.","defaultsRevision":2}"#
    }
    let opus = #"{"thinking":{"type":"adaptive"},"output_config":{"effort":"low"},"max_tokens":2048}"#
    let sonnet = #"{"thinking":{"type":"between_tools"},"output_config":{"effort":"low"},"max_tokens":1024}"#
    for (model, extra, successor) in [("claude-opus-5-5", opus, "claude-opus-5-6"), ("claude-sonnet-5-5", sonnet, "claude-sonnet-5-6")] {
        let moved = try load(saved(model, extra))
        let choice = try #require(ModelCatalog.cleanupChoice(for: moved))
        #expect(choice.id == successor && moved.timeoutSeconds == choice.timeoutSeconds)
        #expect(!moved.enabled && !moved.screenContext && moved.customInstructions == "Keep it short.")
        // A file without parameters ran with the stock ones.
        #expect(ModelCatalog.cleanupChoice(for: try load(#"{"providerID":"anthropic","model":"\#(model)"}"#))?.id == successor)
        // A custom setup of the same model is the user's own and is kept.
        #expect(try load(saved(model, #"{"output_config":{"effort":"medium"}}"#)).model == model)
        #expect(try load(saved(model, extra, provider: "mine")).model == model)
        // So is the old model entered as a custom one after the move.
        var chosen = moved
        chosen.model = model
        chosen.extraBody = try JSONDecoder().decode([String: JSONValue].self, from: Data(extra.utf8))
        #expect(try JSONDecoder().decode(CleanupSettings.self, from: JSONEncoder().encode(chosen)) == chosen)
    }
    // Opus 5.5 Fast is still offered and stays selected.
    let fast = try load(saved("claude-opus-5-5", #"{"thinking":{"type":"adaptive"},"output_config":{"effort":"low"},"max_tokens":2048,"speed":"fast"}"#))
    #expect(ModelCatalog.cleanupChoice(for: fast)?.id == "claude-opus-5-5-fast" && fast.timeoutSeconds == 9)
}
