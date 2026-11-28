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
