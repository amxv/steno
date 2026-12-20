import Foundation
import StenoCore
import Testing

private let fn = HotkeyEvent.fnFlag
private let control: UInt64 = 1 << 18
private let shift: UInt64 = 1 << 17

private func fnKey(_ flags: UInt64, _ time: Double) -> HotkeyEvent { HotkeyEvent(.flagsChanged, code: 63, flags: flags, time: time) }
private func ctrlKey(_ flags: UInt64, _ time: Double) -> HotkeyEvent { HotkeyEvent(.flagsChanged, code: 59, flags: flags, time: time) }

private func intents(_ events: [HotkeyEvent]) throws -> [HotkeyIntent] {
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    var keys = RecordingShortcuts(settings: settings)
    return events.compactMap {
        let decision = keys.handle($0, active: false)
        #expect(!decision.swallow)
        return decision.intent
    }
}

@Test func fnWithControlIsTheDefaultAudioShortcut() throws {
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(settings.hotkey == .modifierTap(.fn))
    #expect(settings.audioHotkey == .modifierChord(.fn, [.control]))
    let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    #expect(loaded.audioHotkey == settings.audioHotkey)
    var clash = settings
    clash.hotkey = .modifierChord(.fn, [.control])
    let fixed = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(clash))
    #expect(fixed.audioHotkey != fixed.hotkey)
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(HotkeyBinding.self, from: Data(#"{"kind":"modifierChord","key":"fn","modifiers":[]}"#.utf8))
    }
}

@Test func fnWithControlRecordsAudioInEitherOrderAndFnAloneDictates() throws {
    // fn first, released first.
    #expect(try intents([fnKey(fn, 0), ctrlKey(fn | control, 0.1), fnKey(control, 0.3), ctrlKey(0, 0.4)]) == [.audio])
    // Control first, released first.
    #expect(try intents([ctrlKey(control, 0), fnKey(fn | control, 0.1), ctrlKey(fn, 0.3), fnKey(0, 0.4)]) == [.audio])
    // With the globe key's second event stream.
    let globeDown = HotkeyEvent(.keyDown, code: 179, flags: fn | control, time: 0.11)
    let globeUp = HotkeyEvent(.keyUp, code: 179, flags: control, time: 0.31)
    #expect(try intents([ctrlKey(control, 0), fnKey(fn | control, 0.1), globeDown, fnKey(control, 0.3), globeUp, ctrlKey(0, 0.4)]) == [.audio])
    #expect(try intents([fnKey(fn, 0), fnKey(0, 0.2)]) == [.toggle])
}

@Test func fnChordNeedsExactlyItsModifiersAndNoOtherKey() throws {
    #expect(try intents([fnKey(fn, 0), fnKey(0, 0.2)]) == [.toggle])
    #expect(try intents([fnKey(fn, 0), ctrlKey(fn | control | shift, 0.1), fnKey(control | shift, 0.3)]).isEmpty)
    let key = HotkeyEvent(.keyDown, code: 0, flags: fn | control, time: 0.2)
    #expect(try intents([fnKey(fn, 0), ctrlKey(fn | control, 0.1), key, fnKey(control, 0.3)]).isEmpty)
    #expect(try intents([fnKey(fn, 0), ctrlKey(fn | control, 0.1), fnKey(control, 1.5)]).isEmpty)
}

@Test func captureRecordsAnFnChord() {
    for events in [[fnKey(fn, 0), ctrlKey(fn | control, 0.1), fnKey(control, 0.3), ctrlKey(0, 0.4)],
                   [ctrlKey(control, 0), fnKey(fn | control, 0.1), ctrlKey(fn, 0.3), fnKey(0, 0.4)]] {
        var capture = HotkeyCapture()
        let results = events.compactMap { capture.handle($0) }
        #expect(results == [.selected(.modifierChord(.fn, [.control]))])
    }
    var capture = HotkeyCapture()
    #expect([fnKey(fn, 0), fnKey(0, 0.2)].compactMap { capture.handle($0) } == [.selected(.modifierTap(.fn))])
}

@Test func savingAudioKeepsOnlyTheNewestRecordings() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    for day in 10...24 { try Data("old".utf8).write(to: folder.appending(path: "steno-2020-01-\(day)T00-00-00Z-AAAA.m4a")) }
    try Data("keep".utf8).write(to: folder.appending(path: "notes.txt"))
    let sample = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Resources/transcription-test.m4a").standardizedFileURL
    let saved = try await AudioExport.save(RecordedAudio(file: sample, duration: 2.4), in: folder)
    let names = try fm.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(names.count == AudioExport.kept + 1)
    #expect(names.contains(saved.lastPathComponent) && names.contains("notes.txt"))
    #expect(!names.contains("steno-2020-01-15T00-00-00Z-AAAA.m4a") && names.contains("steno-2020-01-16T00-00-00Z-AAAA.m4a"))
}
