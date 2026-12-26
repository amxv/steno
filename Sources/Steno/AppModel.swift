import Foundation
import SwiftUI
import StenoCore

final class AppModel: ObservableObject {
    let store: SettingsStore
    let secrets: any SecretStore
    let sessions = ProviderSessions()
    @Published private(set) var settings: AppSettings
    let dictionaryStore: DictionaryStore
    @Published private(set) var entries: [DictionaryEntry]
    private var replacer: DictionaryReplacer
    /// Set by the app, not the command line, so only dictations count toward usage.
    var usage: UsageRecorder?
    /// Shared, so that a dictation and a screen recording don't both explain the same permission.
    var reminders = PermissionReminders()
    private var providerChange: Task<Void, any Error>?
    private var providerRevision = 0

    init(store: SettingsStore = SettingsStore(), secrets: any SecretStore = KeychainSecretStore()) throws {
        self.store = store
        self.secrets = secrets
        settings = try store.load()
        dictionaryStore = DictionaryStore(file: store.file.deletingLastPathComponent().appending(path: "dictionary.json"))
        let saved = try dictionaryStore.load()
        entries = saved
        replacer = DictionaryReplacer(entries: saved)
    }

    /// Applies `update` to the saved dictionary under its lock, so an edit made
    /// from the command line since the last reload is never lost.
    func updateDictionary(_ update: (inout [DictionaryEntry]) -> Void) throws {
        adopt(try dictionaryStore.update(update))
    }

    /// Picks up a dictionary saved by another process, such as `steno dictionary add`.
    func reloadDictionary() {
        guard let saved = try? dictionaryStore.load() else { return }
        adopt(saved)
    }

    private func adopt(_ next: [DictionaryEntry]) {
        guard next != entries else { return }
        entries = next
        replacer = DictionaryReplacer(entries: next)
    }

    /// The dictionary terms cleanup receives, in dictionary order.
    var vocabulary: [String] { entries.map(\.term).filter { !$0.isEmpty } }

    func correct(_ transcript: String) -> String { replacer.apply(to: transcript) }

    /// Applies `update` to the saved settings under the lock shared with the command
    /// line, so an edit such as `steno instructions append` saved since the last
    /// reload is never lost.
    func save(_ update: (inout AppSettings) -> Void) throws {
        guard providerChange == nil else { throw ProviderSettingsError.busy }
        settings = try store.update(update)
    }

    /// Picks up settings saved by another process, such as `steno instructions`.
    /// A provider change in progress saves its own result, so it is left alone.
    func reloadSettings() {
        guard providerChange == nil, let saved = try? store.read(), saved != settings else { return }
        settings = saved
    }

    func saveProvider(id: String, name: String, baseURL: String, kind: ProviderKind = .openAI, key: String?) async throws {
        try await changeProvider {
            var next = self.settings
            try next.saveProvider(id: id, name: name, baseURL: baseURL, kind: kind)
            let oldURL = self.settings.providers.first { $0.id == id }?.baseURL
            let newURL = try next.provider(id: id).baseURL
            var previousKey: String?
            if key != nil, let oldURL, oldURL != newURL {
                // If the app quits between the two stores, the new endpoint must
                // never receive the old endpoint's key.
                previousKey = try await self.secrets.key(for: id)
                if previousKey != nil { try await self.secrets.setKey(nil, for: id) }
            }
            do {
                self.settings = try self.store.update {
                    try $0.saveProvider(id: id, name: name, baseURL: baseURL, kind: kind)
                }
            } catch {
                if let previousKey { try await self.secrets.setKey(previousKey, for: id) }
                throw error
            }
            if key != nil || oldURL != newURL { await self.sessions.remove(providerID: id) }
            if let key {
                try await self.secrets.setKey(key, for: id)
            }
        }
    }

    func deleteProvider(id: String) async throws {
        try await changeProvider {
            self.settings = try await self.store.deleteProvider(id: id, settings: self.settings, secrets: self.secrets)
            await self.sessions.remove(providerID: id)
        }
    }

    private func changeProvider(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        guard providerChange == nil else { throw ProviderSettingsError.busy }
        providerRevision += 1
        let task = Task {
            defer { providerChange = nil }
            try await operation()
        }
        providerChange = task
        try await task.value
    }

    /// `fallback` stands in when Settings has no provider with this ID, for a catalog
    /// model tried from the command line before its provider was added.
    func connection(for id: String, fallback: Provider? = nil) async throws -> ProviderConnection {
        // A recording snapshots its models. Resolve their URLs and credentials for
        // each request, including a fallback launched after a Settings change.
        while true {
            if let providerChange { _ = await providerChange.result; continue }
            let revision = providerRevision
            let provider: Provider
            if let fallback, fallback.id == id, !settings.providers.contains(where: { $0.id == id }) {
                provider = fallback
            } else {
                provider = try settings.provider(id: id)
            }
            let key = try await secrets.key(for: id)
            guard revision == providerRevision else { continue }
            guard let key else { throw ProviderError.unauthorized("Enter an API key for \(provider.name) in Settings.") }
            let session = await sessions.session(for: id, baseURL: provider.baseURL, apiKey: key)
            guard revision == providerRevision else { continue }
            return ProviderConnection(provider: provider, key: key, session: session)
        }
    }

    var transcriptionPipeline: TranscriptionPipeline {
        TranscriptionPipeline(settings: settings, usage: usage) { try await self.connection(for: $0) }
    }

    /// Logs a cleanup reply's usage, when the app records usage.
    func usageHandler(model: String, provider: Provider) -> (@Sendable (CleanupUsage) -> Void)? {
        guard let usage else { return nil }
        return { reply in Task { @MainActor in usage.recordCleanup(reply, model: model, provider: provider) } }
    }

    /// A provider's `GET /models` reply, which DeepInfra uses to publish prices.
    func models(providerID: String) async throws -> Data {
        let endpoint = try await connection(for: providerID)
        return try await endpoint.session.data(for: CleanupClient.modelsRequest(provider: endpoint.provider, apiKey: endpoint.key)).0
    }

    /// True when `config` runs on Anthropic and no Anthropic key is saved.
    func needsAnthropicKey(_ config: CleanupSettings) async -> Bool {
        let anthropic = settings.providers.first { $0.id == config.providerID }?.kind == .anthropic
            || ModelCatalog.cleanupChoice(for: config)?.provider.kind == .anthropic
        guard anthropic else { return false }
        return ((try? await secrets.key(for: config.providerID)) ?? nil) == nil
    }

    /// Cleans what was said in a screen recording. The phrases stay as they were heard if cleanup is
    /// off, fails or loses track of them.
    func clean(_ phrases: [Clip.Notes.Phrase]) async -> [Clip.Notes.Phrase] {
        guard settings.cleanup.enabled, !phrases.isEmpty,
              let reply = try? await clean(ClipSpeech.marked(phrases), target: CleanupTarget(name: "a coding agent", style: .plain),
                                           instructions: ClipSpeech.rule + "\n" + settings.cleanup.customInstructions)
        else { return phrases }
        return ClipSpeech.unmarked(reply.result.text, of: phrases) ?? phrases
    }

    /// Cleans with the saved cleanup model, or with `choice` for this call only.
    /// Without an Anthropic key, a Claude model is replaced by
    /// `ModelCatalog.keylessCleanup` on DeepInfra. `config` is what actually ran.
    /// `screen` is sent only while screen context is on. `instructions` replaces the
    /// saved custom instructions for this call.
    func clean(_ text: String, target: CleanupTarget, choice: ModelCatalog.CleanupChoice? = nil, screen: ScreenContext? = nil,
               instructions: String? = nil) async throws -> (result: CleanupResult, seconds: Double, config: CleanupSettings) {
        let start = ContinuousClock.now
        var config = choice?.applied(to: settings.cleanup) ?? settings.cleanup
        if let instructions { config.customInstructions = instructions }
        var fallback = choice?.provider
        if await needsAnthropicKey(config) {
            let keyless = ModelCatalog.keylessCleanup
            config = keyless.applied(to: config)
            fallback = keyless.provider
        }
        let vocabulary = self.vocabulary
        let screen = config.screenContext ? screen : nil
        let result = try await CleanupRunner.run(text) { @MainActor chunk in
            let endpoint = try await self.connection(for: config.providerID, fallback: fallback)
            return try await CleanupClient(session: endpoint.session, onUsage: self.usageHandler(model: config.model, provider: endpoint.provider)).complete(chunk, target: target, vocabulary: vocabulary,
                screen: screen, provider: endpoint.provider, apiKey: endpoint.key, settings: config)
        }
        let elapsed = start.duration(to: .now).components
        return (result, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18, config)
    }
}
