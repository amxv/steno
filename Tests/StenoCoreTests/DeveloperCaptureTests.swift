import Foundation
import Testing
import StenoCore

@Test func developerCaptureIsOffUntilTheHiddenDefaultIsSet() throws {
    let suite = "steno-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(!DeveloperCapture.isEnabled(defaults))
    defaults.set(true, forKey: DeveloperCapture.defaultsKey)
    #expect(DeveloperCapture.isEnabled(defaults))
    #expect(DeveloperCapture.defaultDirectory == Places.current.support.appending(path: "developer-recordings", directoryHint: .isDirectory))
}

@Test func developerCaptureMovesAudioAndWritesTheRecord() throws {
    let root = URL.temporaryDirectory.appending(path: "steno-capture-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let audio = root.appending(path: "upload.m4a")
    let original = root.appending(path: "upload-original.m4a")
    try Data("trimmed".utf8).write(to: audio)
    try Data("original".utf8).write(to: original)
    let record = DeveloperCapture.Record(
        id: "ID", createdAt: Date(timeIntervalSince1970: 1_800_000_000), appVersion: "1.0", recordingSeconds: 15,
        silenceTrimmedSeconds: 8.5, uploadBytes: 7, targetApp: "Notes", formattingStyle: .plain,
        transcription: TranscriptionSettings(), answeredBy: TranscriptionSettings().primary, fallbackReason: nil,
        transcriptionSeconds: 1.2, rawTranscript: "um hi", dictionaryCorrected: "um hi", vocabularyTerms: 2,
        cleanup: CleanupSettings(), cleanupOutcome: "completed", cleanupSkippedReason: nil, cleanupSeconds: 0.4,
        cleaned: "Hi.", delivered: "Hi.", delivery: "paste_posted")
    let capture = DeveloperCapture(directory: root.appending(path: "archive", directoryHint: .isDirectory))
    let file = try capture.save(record, audio: audio, original: original)
    #expect(file.lastPathComponent.hasSuffix("-ID.json"))
    #expect(!FileManager.default.fileExists(atPath: audio.path) && !FileManager.default.fileExists(atPath: original.path))
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let saved = try decoder.decode(DeveloperCapture.Record.self, from: Data(contentsOf: file))
    #expect(saved.audioFile == file.deletingPathExtension().lastPathComponent + ".m4a")
    #expect(saved.originalAudioFile == file.deletingPathExtension().lastPathComponent + "-original.m4a")
    #expect(try String(contentsOf: capture.directory.appending(path: saved.audioFile), encoding: .utf8) == "trimmed")
    #expect(try String(contentsOf: capture.directory.appending(path: saved.originalAudioFile!), encoding: .utf8) == "original")
    #expect(saved.rawTranscript == "um hi" && saved.delivered == "Hi." && saved.cleanupModel == CleanupSettings().model)
    #expect(saved.transcriptionFallback == TranscriptionSettings.defaultFallback)
}
