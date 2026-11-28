import Foundation
import StenoCore
import Testing

private actor MemorySecrets: SecretStore {
    var keys = [String: String]()
    var rejectDeletion = false
    func key(for id: String) -> String? { keys[id] }
    func setKey(_ key: String?, for id: String) throws {
        if key == nil, rejectDeletion { throw CocoaError(.fileWriteNoPermission) }
        keys[id] = key
    }
    func preventDeletion() { rejectDeletion = true }
}

@Test func addRenameAndDeleteProviderRoundTripsWithoutPersistingKey() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SettingsStore(file: dir.appending(path: "settings.json"))
    let secrets = MemorySecrets()
    var settings = try store.load()
    let id = UUID().uuidString
    try settings.saveProvider(id: id, name: "Example", baseURL: "https://example.com/v1")
    try store.save(settings)
    #expect(try store.load().provider(id: id).name == "Example")
    try settings.saveProvider(id: id, name: "Local", baseURL: "http://localhost:9000/v1")
    try store.save(settings)
    try await secrets.setKey("test-credential", for: id)
    #expect(try store.load().providers.count == AppSettings().providers.count + 1)
    #expect(try store.load().provider(id: id).baseURL.absoluteString == "http://localhost:9000/v1")
    #expect(try !String(contentsOf: store.file, encoding: .utf8).contains("test-credential"))
    let deleted = try await store.deleteProvider(id: id, settings: settings, secrets: secrets)
    #expect(deleted == AppSettings())
    #expect(try store.load() == deleted)
    #expect(await secrets.key(for: id) == nil)
}

@Test func deletionNamesEveryAssignedRoleAndPreservesCredential() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SettingsStore(file: dir.appending(path: "settings.json"))
    var settings = try store.load()
    settings.cleanup = ModelCatalog.keylessCleanup.applied(to: settings.cleanup)
    settings.cleanup.enabled = false
    let secrets = MemorySecrets()
    try await secrets.setKey("keep", for: "deepinfra")
    await #expect(throws: ProviderSettingsError.inUse(["transcription", "fallback transcription", "cleanup"])) {
        try await store.deleteProvider(id: "deepinfra", settings: settings, secrets: secrets)
    }
    #expect(await secrets.key(for: "deepinfra") == "keep")
    #expect(try store.load().providers == AppSettings().providers)
}

@Test func deletionFailureLeavesKeyAndProviderRecoverable() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SettingsStore(file: dir.appending(path: "settings.json"))
    var settings = try store.load()
    try settings.saveProvider(id: "other", name: "Other", baseURL: "https://example.org/v1")
    try store.save(settings)
    let secrets = MemorySecrets()
    try await secrets.setKey("keep", for: "other")

    let future = Data(#"{"schemaVersion":2}"#.utf8)
    try future.write(to: store.file)
    await #expect(throws: SettingsError.self) { try await store.deleteProvider(id: "other", settings: settings, secrets: secrets) }
    #expect(await secrets.key(for: "other") == "keep")
    #expect(try Data(contentsOf: store.file) == future)

    try FileManager.default.removeItem(at: store.file)
    try store.save(settings)
    await secrets.preventDeletion()
    await #expect(throws: CocoaError.self) { try await store.deleteProvider(id: "other", settings: settings, secrets: secrets) }
    #expect(try store.load() == settings)
    #expect(await secrets.key(for: "other") == "keep")
}

@Test func missingRoleProviderHasReadableError() {
    var settings = AppSettings()
    settings.transcription.providerID = "missing"
    do {
        _ = try settings.provider(id: settings.transcription.providerID)
        Issue.record("Expected missing provider")
    } catch { #expect(error.localizedDescription.contains("provider is missing")) }
}

@Test func restrictsBaseURLsToSecureEndpointsOrLoopback() throws {
    for url in ["https://provider.example/v1", "http://localhost:1234/v1", "http://127.255.3.1/v1",
                "http://[::1]:8080/v1", "http://[0:0:0:0:0:0:0:1]/v1"] {
        #expect(try Provider.validatedBaseURL(url).scheme != nil)
    }
    for url in ["/v1", "ftp://localhost/v1", "http://192.168.0.1", "http://localhost.example/v1",
                "http://127.0.0.1.evil.test/v1", "https://user:secret@example.org", "https://example.org?key=secret",
                "https://example.org#fragment", "http://localhost:65536", "https://"] {
        #expect(throws: ProviderSettingsError.invalidBaseURL) { try Provider.validatedBaseURL(url) }
    }
}

@Test func aChangedEndpointOrCredentialGetsAFreshSession() async {
    let sessions = ProviderSessions()
    let firstURL = URL(string: "https://first.example/v1")!
    let nextURL = URL(string: "https://second.example/v1")!
    let first = await sessions.session(for: "id", baseURL: firstURL, apiKey: "one")
    #expect(await sessions.session(for: "id", baseURL: firstURL, apiKey: "one") === first)
    let moved = await sessions.session(for: "id", baseURL: nextURL, apiKey: "one")
    #expect(moved !== first)
    let rotated = await sessions.session(for: "id", baseURL: nextURL, apiKey: "two")
    #expect(rotated !== moved)
    await sessions.remove(providerID: "id")
    #expect(await sessions.session(for: "id", baseURL: nextURL, apiKey: "two") !== rotated)
}
