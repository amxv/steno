import Foundation
import Testing
import StenoCore

@Test func appendAddsEachRuleOnceOnItsOwnLine() throws {
    var text = ""
    #expect(try InstructionsEdit.append("  Keep requests as requests. ", to: &text))
    #expect(try InstructionsEdit.append("Write numbers as digits.", to: &text))
    #expect(text == "Keep requests as requests.\nWrite numbers as digits.")
    #expect(try !InstructionsEdit.append("keep  requests as REQUESTS.", to: &text))
    #expect(throws: InstructionsEdit.Failure.empty) { try InstructionsEdit.append(" \n", to: &text) }
    #expect(InstructionsEdit.lines("  a \n\n b\n") == ["a", "b"])
}

@Test func removeTakesAWholeRuleOrOneUniquePassage() throws {
    var text = "Keep requests as requests.\n\nThe speech model often hears it wrong.\nWrite numbers as digits."
    try InstructionsEdit.remove("keep requests as requests.", from: &text)
    #expect(text == "The speech model often hears it wrong.\nWrite numbers as digits.")
    try InstructionsEdit.remove("often", from: &text)
    #expect(text == "The speech model hears it wrong.\nWrite numbers as digits.")
    #expect(throws: InstructionsEdit.Failure.ambiguous("s")) { try InstructionsEdit.remove("s", from: &text) }
    #expect(throws: InstructionsEdit.Failure.notFound("banana")) { try InstructionsEdit.remove("banana", from: &text) }
    try InstructionsEdit.remove("Write numbers as digits.", from: &text)
    try InstructionsEdit.remove("The speech model hears it wrong.", from: &text)
    #expect(text.isEmpty)
}

@Test func settingsUpdateAppliesToTheSavedFileUnderTheSharedLock() throws {
    let folder = URL.temporaryDirectory.appending(path: "steno-settings-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = SettingsStore(file: folder.appending(path: "settings.json"))
    #expect(try store.read() == nil)
    #expect(!FileManager.default.fileExists(atPath: store.file.path))

    // One process's in-memory copy is stale once another saves; an update still
    // starts from the file, so neither change is lost.
    let stale = try store.update { $0.cleanup.screenContext = false }
    try store.update { $0.cleanup.customInstructions = "Write numbers as digits." }
    let saved = try store.update { $0.launchAtLogin = true }
    #expect(stale.cleanup.customInstructions.isEmpty)
    #expect(saved.cleanup.customInstructions == "Write numbers as digits." && !saved.cleanup.screenContext && saved.launchAtLogin)
    #expect(try store.read() == saved)
    #expect(FileManager.default.fileExists(atPath: store.file.path + ".lock"))

    // A failed transform saves nothing, and a newer document is never replaced.
    #expect(throws: InstructionsEdit.Failure.self) {
        try store.update { try InstructionsEdit.remove("banana", from: &$0.cleanup.customInstructions) }
    }
    #expect(try store.read() == saved)
    try Data(#"{"schemaVersion": 99}"#.utf8).write(to: store.file)
    #expect(throws: SettingsError.self) { try store.update { $0.launchAtLogin = false } }
}
