import Foundation
import SwiftUI
import StenoCore

final class AppModel: ObservableObject {
    let store: SettingsStore
    let secrets: any SecretStore
    let sessions = ProviderSessions()
    @Published private(set) var settings: AppSettings

    init(store: SettingsStore = SettingsStore(), secrets: any SecretStore = KeychainSecretStore()) throws {
        self.store = store
        self.secrets = secrets
        settings = try store.load()
    }

    func save(_ update: (inout AppSettings) -> Void) throws {
        var next = settings
        update(&next)
        try store.save(next)
        settings = next
    }

    func transcribe(file: URL) async throws -> (text: String, seconds: Double) {
        let config = settings.transcription
        let provider = try settings.provider(id: config.providerID)
        guard let key = try await secrets.key(for: provider.id) else { throw KeyError.missing }
        let session = await sessions.session(for: provider.id)
        let audio = try Data(contentsOf: file, options: .mappedIfSafe)
        let start = ContinuousClock.now
        let text = try await TranscriptionClient(session: session)
            .transcribe(audio: audio, provider: provider, apiKey: key, model: config.model, language: config.language)
        let elapsed = start.duration(to: .now).components
        return (text, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    func clean(_ text: String, target: CleanupTarget, vocabulary: [String] = []) async throws -> (result: CleanupResult, seconds: Double) {
        let start = ContinuousClock.now
        let config = settings.cleanup
        let result = try await CleanupGuard.run(input: text) {
            let provider = try settings.provider(id: config.providerID)
            guard let key = try await secrets.key(for: provider.id) else { throw KeyError.missing }
            let session = await sessions.session(for: provider.id)
            return try await CleanupClient(session: session).complete(text, target: target, vocabulary: vocabulary,
                                                                      provider: provider, apiKey: key, settings: config)
        }
        let elapsed = start.duration(to: .now).components
        return (result, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }
}
