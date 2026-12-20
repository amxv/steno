import AVFAudio
import StenoCore
import Testing

@Test func audioComboShortcutSwallowsRepeatsAndRelease() throws {
    var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    settings.audioHotkey = .keyCombo(keyCode: 0, modifiers: [.control, .option, .shift, .command])
    var keys = RecordingShortcuts(settings: settings)
    let oldFlags: UInt64 = (1 << 18) | (1 << 19)
    let old = keys.handle(.init(.keyDown, code: 0, flags: oldFlags, time: 0), active: false)
    #expect(old.intent == nil && !old.swallow)
    let flags: UInt64 = oldFlags | (1 << 17) | (1 << 20)
    let start = keys.handle(.init(.keyDown, code: 0, flags: flags, time: 0), active: false)
    #expect(start.intent == .audio && start.swallow)
    let held = keys.handle(.init(.keyDown, code: 0, flags: flags, time: 1, isRepeat: true), active: true)
    #expect(held.intent == nil && held.swallow)
    #expect(keys.handle(.init(.keyUp, code: 0, flags: 0, time: 2), active: true).swallow)
    #expect(keys.handle(.init(.keyDown, code: 53, flags: 0, time: 3), active: true).intent == .cancel)
    var legacy = settings
    legacy.hotkey = settings.audioHotkey
    let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(legacy))
    #expect(loaded.hotkey == legacy.hotkey)
    #expect(loaded.audioHotkey != loaded.hotkey)
}

@Test func audioStopsLocallyAndRetriesWithoutTranscribing() {
    let audio = RecordedAudio(file: URL(filePath: "/tmp/sample.m4a"), duration: 2)
    for stop in [DictationSession.Event.toggleAudio, .toggle, .deviceChanged, .limitReached] {
        var session = DictationSession()
        #expect(session.handle(.toggleAudio) == [.prepare])
        #expect(session.audioOnly)
        #expect(session.handle(.ready) == [.startRecording])
        #expect(session.handle(stop) == [.stopRecording])
        #expect(session.handle(.recordingFinished(audio)) == [.save(audio)])
        #expect(session.handle(.failure("disk full")) == [.reset, .error("disk full")])
        #expect(session.handle(.retry) == [.save(audio)])
        var cancelled = session
        #expect(cancelled.handle(.cancel) == [.reset])
        #expect(cancelled.handle(.saved(copied: true)).isEmpty)
        #expect(session.handle(.saved(copied: true)) == [.reset, .toast("Audio path copied")])
        #expect(session.recordingForRetry == nil)
        _ = session.handle(.toggle)
        #expect(!session.audioOnly)
        _ = session.handle(.ready)
        #expect(session.handle(.toggleAudio) == [.stopRecording])
        #expect(session.handle(.recordingFinished(audio)) == [.save(audio)])
    }
}

@Test func audioMessagePreservesPausesAndFitsListeningLimits() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let writer = try AudioFileWriter(url: folder.appending(path: "temp.m4a"), audioOnly: true)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
    silence.frameLength = 16_000
    silence.floatChannelData![0].update(repeating: 0, count: 16_000)
    for _ in 0..<1198 { #expect(try !writer.append(silence).reachedLimit) }
    #expect(try writer.append(silence).reachedLimit)
    let recording = try writer.finish()
    #expect(recording.trimmedSeconds == 0)
    let saved = try await AudioExport.save(recording, in: folder.appending(path: "saved"))
    try fm.removeItem(at: recording.file)
    let output = try AVAudioFile(forReading: saved)
    #expect(saved.pathExtension == "m4a")
    #expect((1198...1200).contains(Double(output.length) / output.processingFormat.sampleRate))
    #expect(try saved.resourceValues(forKeys: [.fileSizeKey]).fileSize! <= 50 * 1024 * 1024)
}
