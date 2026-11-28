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

    func updateDictionary(_ update: (inout [DictionaryEntry]) -> Void) throws {
        var next = entries
        update(&next)
        try dictionaryStore.save(next)
        entries = next
        replacer = DictionaryReplacer(entries: next)
    }

    func correct(_ transcript: String) -> String { replacer.apply(to: transcript) }

    func save(_ update: (inout AppSettings) -> Void) throws {
        guard providerChange == nil else { throw ProviderSettingsError.busy }
        var next = settings
        update(&next)
        try store.save(next)
        settings = next
    }

    func saveProvider(id: String, name: String, baseURL: String, key: String?) async throws {
        try await changeProvider {
            var next = self.settings
            try next.saveProvider(id: id, name: name, baseURL: baseURL)
            let oldURL = self.settings.providers.first { $0.id == id }?.baseURL
            let newURL = try next.provider(id: id).baseURL
            var previousKey: String?
            if key != nil, let oldURL, oldURL != newURL {
                // If the app quits between the two stores, the new endpoint must
                // never receive the old endpoint's key.
                previousKey = try await self.secrets.key(for: id)
                if previousKey != nil { try await self.secrets.setKey(nil, for: id) }
            }
            do { try self.store.save(next) }
            catch {
                if let previousKey { try await self.secrets.setKey(previousKey, for: id) }
                throw error
            }
            self.settings = next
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

    func connection(for id: String) async throws -> ProviderConnection {
        // A recording snapshots its models. Resolve their URLs and credentials for
        // each request, including a fallback launched after a Settings change.
        while true {
            if let providerChange { _ = await providerChange.result; continue }
            let revision = providerRevision
            let provider = try settings.provider(id: id)
            let key = try await secrets.key(for: id)
            guard revision == providerRevision else { continue }
            guard let key else { throw ProviderError.unauthorized("Enter an API key for \(provider.name) in Settings.") }
            let session = await sessions.session(for: id, baseURL: provider.baseURL, apiKey: key)
            guard revision == providerRevision else { continue }
            return ProviderConnection(provider: provider, key: key, session: session)
        }
    }

    var transcriptionPipeline: TranscriptionPipeline {
        TranscriptionPipeline(settings: settings, connection: connection)
    }

    func clean(_ text: String, target: CleanupTarget) async throws -> (result: CleanupResult, seconds: Double) {
        let start = ContinuousClock.now
        let config = settings.cleanup
        let vocabulary = entries.map(\.term).filter { !$0.isEmpty }
        let result = try await CleanupRunner.run(text) { @MainActor chunk in
            let endpoint = try await self.connection(for: config.providerID)
            return try await CleanupClient(session: endpoint.session).complete(chunk, target: target, vocabulary: vocabulary,
                provider: endpoint.provider, apiKey: endpoint.key, settings: config)
        }
        let elapsed = start.duration(to: .now).components
        return (result, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }
}
