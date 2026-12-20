import Foundation
import Testing
@testable import StenoCore

private func temporaryFolder() throws -> URL {
    let root = URL.temporaryDirectory.appending(path: "steno-loop-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func record(_ id: String, at date: Date, raw: String = "um hi") -> DeveloperCapture.Record {
    DeveloperCapture.Record(
        id: id, createdAt: date, appVersion: "1.0", recordingSeconds: 3, silenceTrimmedSeconds: 0, uploadBytes: 7,
        targetApp: "Notes", formattingStyle: .plain, transcription: TranscriptionSettings(),
        answeredBy: TranscriptionSettings().primary, fallbackReason: nil, transcriptionSeconds: 1, rawTranscript: raw,
        dictionaryCorrected: raw, vocabularyTerms: 1, cleanup: CleanupSettings(), cleanupOutcome: "guardRejected",
        cleanupSkippedReason: "The cleanup response failed the text checks.", cleanupSeconds: 0.4, cleaned: raw,
        delivered: raw, delivery: "paste_posted", vocabulary: ["Quorvex"], cleanupRejectedOutput: "<transcript>")
}

private func save(_ record: DeveloperCapture.Record, to capture: DeveloperCapture, in root: URL) throws -> URL {
    let audio = root.appending(path: "\(record.id).m4a")
    let original = root.appending(path: "\(record.id)-original.m4a")
    try Data("audio".utf8).write(to: audio)
    try Data("original".utf8).write(to: original)
    return try capture.save(record, audio: audio, original: original)
}

@Test func archiveListsNewestFirstAndFindsByIdPrefixAndStem() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = DeveloperCapture(directory: root.appending(path: "archive", directoryHint: .isDirectory))
    #expect(throws: DeveloperCapture.LookupError.empty) { try capture.find("latest") }
    let now = Date()
    _ = try save(record("AAAA-1", at: now.addingTimeInterval(-60)), to: capture, in: root)
    let newest = try save(record("BBBB-2", at: now), to: capture, in: root)
    _ = try save(record("AAAA-3", at: now.addingTimeInterval(-30)), to: capture, in: root)
    try Data("not json".utf8).write(to: capture.directory.appending(path: "20260101-000000-broken.json"))
    let all = try capture.list()
    #expect(all.map(\.record.id) == ["BBBB-2", "AAAA-3", "AAAA-1"])
    #expect(try capture.find("latest").record.id == "BBBB-2")
    #expect(try capture.find("bbbb").recordFile.lastPathComponent == newest.lastPathComponent)
    #expect(try capture.find(newest.deletingPathExtension().lastPathComponent).record.id == "BBBB-2")
    #expect(try capture.find("AAAA-3").audio.lastPathComponent.hasSuffix("AAAA-3.m4a"))
    #expect(try FileManager.default.fileExists(atPath: capture.find("AAAA-3").originalAudio!.path))
    #expect(throws: DeveloperCapture.LookupError.ambiguous("aaaa")) { try capture.find("aaaa") }
    #expect(throws: DeveloperCapture.LookupError.notFound("zzz")) { try capture.find("zzz") }
    let saved = try capture.find("latest").record
    #expect(saved.vocabulary == ["Quorvex"] && saved.cleanupRejectedOutput == "<transcript>")
}

@Test func archiveDeletesCapturesOlderThanTwelveHoursWithTheirAudio() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = DeveloperCapture(directory: root.appending(path: "archive", directoryHint: .isDirectory))
    let now = Date()
    _ = try save(record("OLD", at: now.addingTimeInterval(-13 * 3600)), to: capture, in: root)
    _ = try save(record("FRESH", at: now.addingTimeInterval(-11 * 3600)), to: capture, in: root)
    // Saving prunes, so the expired capture is already gone.
    var names = try FileManager.default.contentsOfDirectory(atPath: capture.directory.path)
    #expect(names.count == 3 && names.allSatisfy { $0.contains("FRESH") })
    // An orphaned recording without a record ages by its file date.
    let orphan = capture.directory.appending(path: "20200101-000000-ORPHAN.m4a")
    try Data("audio".utf8).write(to: orphan)
    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-20 * 3600)], ofItemAtPath: orphan.path)
    let unrelated = capture.directory.appending(path: "notes.txt")
    try Data("keep".utf8).write(to: unrelated)
    #expect(try capture.prune(now: now) == 1)
    #expect(try capture.prune(now: now.addingTimeInterval(2 * 3600)) == 3)
    names = try FileManager.default.contentsOfDirectory(atPath: capture.directory.path)
    #expect(names == ["notes.txt"])
    #expect(try DeveloperCapture(directory: root.appending(path: "missing")).prune() == 0)
}

@Test func archiveKeepsOnlyTheNewestCaptures() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = DeveloperCapture(directory: root.appending(path: "archive", directoryHint: .isDirectory))
    let now = Date()
    for minute in 0..<(DeveloperCapture.kept + 2) {
        _ = try save(record("C\(minute)", at: now.addingTimeInterval(Double(minute) * 60)), to: capture, in: root)
    }
    let ids = try capture.list().map(\.record.id)
    #expect(ids.count == DeveloperCapture.kept)
    #expect(ids.first == "C\(DeveloperCapture.kept + 1)" && !ids.contains("C0") && !ids.contains("C1"))
}

@Test func archiveCopiesAudioWhenTheRecordingMustStayForRetry() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let capture = DeveloperCapture(directory: root.appending(path: "archive", directoryHint: .isDirectory))
    let audio = root.appending(path: "retry.m4a")
    try Data("audio".utf8).write(to: audio)
    var failed = record("FAILED", at: Date(), raw: "")
    failed.transcriptionAnsweredBy = nil
    failed.transcriptionError = "The transcription provider timed out."
    try capture.save(failed, audio: audio, original: nil, copy: true)
    #expect(FileManager.default.fileExists(atPath: audio.path))
    let stored = try capture.find("latest")
    #expect(stored.record.transcriptionError == "The transcription provider timed out.")
    #expect(stored.record.transcriptionAnsweredBy == nil && stored.originalAudio == nil)
    #expect(try Data(contentsOf: stored.audio) == Data("audio".utf8))
}

@Test func olderCaptureRecordsStillDecode() throws {
    let json = """
    {"id":"X","createdAt":"2026-11-28T09:28:59Z","appVersion":"0.1.1","audioFile":"a.m4a","recordingSeconds":1,
     "silenceTrimmedSeconds":0,"uploadBytes":1,"targetApp":"Notes","formattingStyle":"plain",
     "transcriptionPrimary":{"providerID":"deepinfra","model":"m"},"transcriptionLanguage":"en",
     "transcriptionAnsweredBy":{"providerID":"deepinfra","model":"m"},"transcriptionSeconds":1,"rawTranscript":"hi",
     "dictionaryCorrected":"hi","vocabularyTerms":0,"cleanupEnabled":true,"cleanupProviderID":"deepinfra",
     "cleanupModel":"c","cleanupOutcome":"completed","cleanupSeconds":0.2,"cleaned":"Hi.","delivered":"Hi.",
     "delivery":"paste_posted"}
    """
    let decoded = try DeveloperCapture.decoder.decode(DeveloperCapture.Record.self, from: Data(json.utf8))
    #expect(decoded.vocabulary == nil && decoded.transcriptionError == nil && decoded.cleaned == "Hi.")
}

@Test func dictionaryEditsMergeSoundAlikesAndRefuseConflicts() throws {
    var entries = [DictionaryEntry(term: "wispr flow", soundsLike: ["whisper flow"])]
    let merged = try DictionaryEdit.add(term: " Wispr  Flow ", soundsLike: ["Whisper Flow", "swispa flow", " "], to: &entries)
    #expect(entries.count == 1 && merged.term == "Wispr Flow" && merged.soundsLike == ["whisper flow", "swispa flow"])
    try DictionaryEdit.add(term: "Nemotron", soundsLike: ["nemo tron"], to: &entries)
    #expect(entries.map(\.term) == ["Wispr Flow", "Nemotron"])
    #expect(throws: DictionaryEdit.Failure.aliasTaken(alias: "whisper flow", term: "Wispr Flow")) {
        try DictionaryEdit.add(term: "Whisper", soundsLike: ["whisper flow"], to: &entries)
    }
    #expect(throws: DictionaryEdit.Failure.emptyTerm) { try DictionaryEdit.add(term: "  ", soundsLike: [], to: &entries) }
    try DictionaryEdit.remove(term: "wispr flow", soundsLike: ["SWISPA FLOW"], from: &entries)
    #expect(entries[0].soundsLike == ["whisper flow"])
    #expect(throws: DictionaryEdit.Failure.self) { try DictionaryEdit.remove(term: "Wispr Flow", soundsLike: ["nope"], from: &entries) }
    try DictionaryEdit.remove(term: "nemotron", from: &entries)
    #expect(entries.map(\.term) == ["Wispr Flow"])
    #expect(throws: DictionaryEdit.Failure.notFound("Missing")) { try DictionaryEdit.remove(term: "Missing", from: &entries) }
}

@Test func concurrentDictionaryUpdatesKeepEveryEdit() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DictionaryStore(file: root.appending(path: "dictionary.json"))
    try store.save([DictionaryEntry(term: "Existing")])
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<40 {
            group.addTask {
                _ = try? DictionaryStore(file: store.file).update { entries in
                    try DictionaryEdit.add(term: "Term\(index)", soundsLike: ["alias \(index)"], to: &entries)
                }
            }
        }
    }
    let saved = try store.load()
    #expect(saved.count == 41 && saved.first?.term == "Existing")
    #expect(Set(saved.map(\.term)) == Set(["Existing"] + (0..<40).map { "Term\($0)" }))
    // A failed edit leaves the saved dictionary untouched.
    #expect(throws: DictionaryEdit.Failure.self) { try store.update { try DictionaryEdit.remove(term: "Missing", from: &$0) } }
    #expect(try store.load() == saved)
}

@Test func rejectedCleanupRepliesAreKeptForCapture() async throws {
    let single = try await CleanupRunner.run("send the report") { _ in "<transcript>nope</transcript>" }
    #expect(single.outcome == .guardRejected && single.text == "send the report")
    #expect(single.rejectedOutput == "<transcript>nope</transcript>")
    let sentence = "This sentence has exactly ten words in it right now."
    let long = Array(repeating: sentence, count: 20).joined(separator: " ")
    let chunked = try await CleanupRunner.run(long) { chunk in chunk.hasPrefix("This") && chunk.count < 1000 ? "" : chunk }
    #expect(chunked.outcome == .guardRejected)
    #expect(chunked.rejectedOutput?.hasPrefix("[chunk 1 of ") == true)
    let fine = try await CleanupRunner.run("send the report") { _ in "Send the report." }
    #expect(fine.rejectedOutput == nil && fine.outcome == .completed)
}

@Test func folderWatcherSeesAtomicSavesFromAnotherStore() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let changes = AsyncStream<Void>.makeStream()
    let watcher = try #require(FolderWatcher(folder: root, queue: .global()) { changes.continuation.yield() })
    defer { watcher.stop() }
    try DictionaryStore(file: root.appending(path: "dictionary.json")).update {
        try DictionaryEdit.add(term: "Quorvex", soundsLike: ["core vex"], to: &$0)
    }
    let stream = changes.stream
    let fired = await withTaskGroup(of: Bool.self) { group in
        group.addTask { var iterator = stream.makeAsyncIterator(); return await iterator.next() != nil }
        group.addTask { try? await Task.sleep(for: .seconds(5)); return false }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
    }
    #expect(fired)
    #expect(try DictionaryStore(file: root.appending(path: "dictionary.json")).load().map(\.term) == ["Quorvex"])
    #expect(FolderWatcher(folder: root.appending(path: "missing")) {} == nil)
}
