import AppKit
import StenoCore
import Testing

@Test func copyingAudioIsOptInAndPersists() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = SettingsStore(file: folder.appending(path: "settings.json"))
    #expect(try !JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).copyDictationAudioPath)
    try store.update { $0.copyDictationAudioPath = true }
    #expect(try store.load().copyDictationAudioPath)
}

@MainActor @Test func pasteReadsTranscriptBeforeAudioPathEvenForSlowReaders() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let path = "/tmp/audio message.m4a"
    var pasted: String?
    let result = try await DictationClipboard.copyPath(path, afterPasting: "Hello!", to: board) {
        Task { @MainActor in
            try await Task.sleep(for: .milliseconds(300))
            pasted = board.string(forType: .string)
        }
    }
    #expect(pasted == "Hello!")
    #expect(result == .copied)
    #expect(board.string(forType: .string) == path)
}

@MainActor @Test func newerCopiesWinAndNoFieldGetsJustThePath() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let path = "/tmp/audio.m4a"
    let result = try await DictationClipboard.copyPath(path, afterPasting: "Hello!", to: board) {
        #expect(board.string(forType: .string) == "Hello!")
        board.clearContents()
        board.setString("Newer copy", forType: .string)
    }
    #expect(result == .changed)
    #expect(board.string(forType: .string) == "Newer copy")
    let direct = try await DictationClipboard.copyPath(path, afterPasting: "Hello!", to: board, postPaste: nil)
    #expect(direct == .copied)
    #expect(board.string(forType: .string) == path)
}

@MainActor @Test func textViewGetsTranscriptAndClipboardGetsPlayableFile() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sample = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Resources/transcription-test.m4a").standardizedFileURL
    let saved = try await AudioExport.save(RecordedAudio(file: sample, duration: 2.4), in: folder)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    _ = NSApplication.shared
    let field = NSTextView(frame: .zero)
    field.string = "Draft: "
    field.setSelectedRange(NSRange(location: 7, length: 0))
    let result = try await DictationClipboard.copyPath(saved.path, afterPasting: "Hello!", to: board) {
        #expect(field.readSelection(from: board, type: .string))
    }
    #expect(field.string == "Draft: Hello!")
    #expect(result == .copied)
    let path = try #require(board.string(forType: .string))
    #expect(path == saved.path)
    #expect(try Data(contentsOf: URL(filePath: path)) == Data(contentsOf: sample))
}
