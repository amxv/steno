import Foundation
import Testing
import StenoCore

private func directory() -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString) }

@Test func historyKeepsNewestFiftyAndRoundTripsAllFields() throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = HistoryStore(file: dir.appending(path: "history.json"))
    #expect(try store.load().isEmpty)
    let entries = (0...50).map { index in
        HistoryEntry(createdAt: Date(timeIntervalSince1970: Double(index)), text: "final \(index)",
                     rawText: "raw \(index)", appName: "Notes", durationSeconds: 3.25)
    }
    for entry in entries { try store.append(entry) }
    let reopened = HistoryStore(file: store.file)
    #expect(try reopened.load() == Array(entries.reversed().prefix(50)))
    let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.file)) as? [String: Any])
    let rows = try #require(object["entries"] as? [[String: Any]])
    #expect(rows.count == 50)
    #expect(rows[0]["createdAt"] as? String == "1970-01-01T00:00:50Z")
    #expect(Set(rows[0].keys) == ["id", "createdAt", "text", "rawText", "appName", "durationSeconds"])
    try reopened.clear()
    #expect(try store.load().isEmpty)
}

@Test func historyLoadsMissingMetadataAndPreservesUnknownSchemas() throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = HistoryStore(file: dir.appending(path: "history.json"))
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(#"{"entries":[{"text":"old dictation"}]}"#.utf8).write(to: store.file)
    let entry = try #require(store.load().first)
    #expect(entry.text == "old dictation" && entry.rawText == entry.text)
    #expect(entry.appName.isEmpty && entry.durationSeconds == 0)
    let future = Data(#"{"schemaVersion":2,"entries":"different"}"#.utf8)
    try future.write(to: store.file)
    #expect(throws: HistoryStore.HistoryError.self) { try store.load() }
    #expect(throws: HistoryStore.HistoryError.self) { try store.append(entry) }
    #expect(throws: HistoryStore.HistoryError.self) { try store.clear() }
    #expect(try Data(contentsOf: store.file) == future)
}

@Test func recentPreviewCollapsesWhitespaceAndLeavesOriginalIntact() {
    let text = "Heading\n\n\t" + String(repeating: "🙌🏽", count: 75)
    let entry = HistoryEntry(text: text, rawText: text, appName: "Notes", durationSeconds: 1)
    #expect(entry.preview == "Heading " + String(repeating: "🙌🏽", count: 51) + "…")
    #expect(entry.text == text)
}

@Test func lastAppendComesFirstForSameTimestamp() throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = HistoryStore(file: dir.appending(path: "history.json"))
    let date = Date.now
    let first = HistoryEntry(createdAt: date, text: "one", rawText: "one", appName: "Notes", durationSeconds: 1)
    let second = HistoryEntry(createdAt: date, text: "two", rawText: "two", appName: "Notes", durationSeconds: 1)
    try store.append(first)
    try store.append(second)
    #expect(try store.load() == [second, first])
}
