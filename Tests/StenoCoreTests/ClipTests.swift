import AVFoundation
import Foundation
@testable import StenoCore
import Testing

private let rate = 16_000.0

/// Quiet noise with tones at the given seconds.
private func recording(_ length: Double, speech: [ClosedRange<Double>], noise: Float = 0.0005) -> [Float] {
    var random = SystemRandomNumberGenerator()
    return (0..<Int(length * rate)).map { index in
        let at = Double(index) / rate
        let hiss = Float.random(in: -noise...noise, using: &random)
        return speech.contains { $0.contains(at) } ? hiss + 0.2 * Float(sin(at * 2 * .pi * 220)) : hiss
    }
}

@Test func phrasesKeepTheirPlace() {
    let samples = recording(12, speech: [1.0...2.5, 2.8...3.4, 6.0...7.0])
    let found = SpeechSplitter.phrases(samples, rate: rate)
    #expect(found.count == 2)
    #expect(abs(Double(found[0].lowerBound) / rate - 0.85) < 0.05)
    #expect(abs(Double(found[0].upperBound) / rate - 3.65) < 0.05)
    #expect(abs(Double(found[1].lowerBound) / rate - 5.85) < 0.05)
}

@Test func silenceAndClicksAreNotPhrases() {
    #expect(SpeechSplitter.phrases(recording(5, speech: []), rate: rate).isEmpty)
    #expect(SpeechSplitter.phrases(recording(5, speech: [2.0...2.05]), rate: rate).isEmpty)
    #expect(SpeechSplitter.phrases([], rate: rate).isEmpty)
    // Steady noise from a fan is as loud as quiet speech, but it never pauses.
    #expect(SpeechSplitter.phrases(recording(5, speech: [], noise: 0.02), rate: rate).isEmpty)
}

@Test func longSpeechIsCutWithoutLosingAnything() {
    let found = SpeechSplitter.phrases(recording(70, speech: [1...69]), rate: rate)
    #expect(found.count >= 4)
    #expect(found.allSatisfy { Double($0.count) / rate <= 20.5 })
    #expect(zip(found, found.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
}

@Test func clipTextNamesThePathAndOrdersEvents() throws {
    let clip = Clip(folder: URL(filePath: "/tmp/my clips/2026-12-23-143900", directoryHint: .isDirectory))
    let timeline = try JSONDecoder().decode(Clip.Timeline.self, from: Data("""
    {"started_at": 1.5, "seconds": 62.4, "audio": ["system", "microphone"], "flickers": [
      {"at": 8.2, "seconds": 0.03, "area": {"x": 0, "y": 0, "w": 32, "h": 16}},
      {"at": 1.0, "seconds": 0.03, "area": {"x": 90, "y": 0, "w": 16, "h": 16}}, {"at": 2.0, "seconds": 0.03, "area": {"x": 90, "y": 0, "w": 16, "h": 16}},
      {"at": 3.0, "seconds": 0.03, "area": {"x": 90, "y": 0, "w": 16, "h": 16}}], "more": 1}
    """.utf8))
    let notes = Clip.Notes(speech: [.init(at: 3.9, text: "When I open this,"), .init(at: 9, text: "it flickers.")],
                           clicks: [.init(at: 7.1, on: "\"Settings\" button in goldengoose", right: false)])
    #expect(clip.text(timeline, notes: notes) == """
    Screen recording, 1:02
    /tmp/my clips/2026-12-23-143900
    Look closer with `steno clips show 2026-12-23-143900`, see `steno help clips`.

    0:03  When I open this,
    0:07  [clicked "Settings" button in goldengoose]
    0:08  [something flickered]
    0:09  it flickers.
    """)
    let waiting = clip.text(timeline, notes: .init(speechState: .pending))
    #expect(waiting.contains("still being transcribed. Get it with `steno clips text 2026-12-23-143900`."))
    let bare = clip.text(try JSONDecoder().decode(Clip.Timeline.self, from: Data(#"{"started_at":1,"seconds":5,"audio":[],"flickers":[]}"#.utf8)),
                         notes: .init(speechState: .none))
    #expect(bare.split(separator: "\n").count == 3)
}

@Test func onlyOldClipsArePruned() throws {
    let fm = FileManager.default
    let library = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? fm.removeItem(at: library) }
    func make(_ name: String, finished: Bool = true) throws {
        try fm.createDirectory(at: library.appending(path: name), withIntermediateDirectories: true)
        if finished { try Data("{}".utf8).write(to: library.appending(path: "\(name)/timeline.json")) }
    }
    for day in 10...14 { try make("2026-12-\(day)-101500") }
    try make("2026-12-09-101500", finished: false)
    try make("holiday")
    Clip.prune(in: library, keeping: 3)
    let left = try fm.contentsOfDirectory(atPath: library.path).sorted()
    #expect(left == ["2026-12-09-101500", "2026-12-12-101500", "2026-12-13-101500", "2026-12-14-101500", "holiday"])
    #expect(Clip.find("latest", in: library)?.folder.lastPathComponent == "2026-12-14-101500")
    #expect(Clip.find("2026-12-12-101500", in: library) != nil)
    #expect(Clip.find("2026-12-10-101500", in: library) == nil)
    let date = Date(timeIntervalSince1970: 1_798_016_340)
    #expect(Clip.new(at: date, timeZone: TimeZone(identifier: "Asia/Kolkata")!, in: library).folder.lastPathComponent == "2026-12-23-142900")
}

@Test func audioTrackKeepsItsDelay() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sound = folder.appending(path: "sound.m4a")
    try await ClipAudio.write(recording(3, speech: [1...2])[...], to: sound)
    // The same sound, half a second later in a movie, as when a microphone starts late.
    let movie = AVMutableComposition()
    let track = try #require(movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
    let asset = AVURLAsset(url: sound)
    let source = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    try track.insertTimeRange(try await source.load(.timeRange), of: source,
                              at: CMTime(seconds: 0.5, preferredTimescale: 600))
    withExtendedLifetime(asset) {}
    let video = folder.appending(path: "video.mov")
    let export = try #require(AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough))
    try await export.export(to: video, as: .mov)
    let samples = try await ClipAudio.samples(of: video, track: 0)
    let found = SpeechSplitter.phrases(samples, rate: ClipAudio.rate)
    #expect(found.count == 1)
    #expect(abs(Double(try #require(found.first).lowerBound) / ClipAudio.rate - 1.35) < 0.12)
    await #expect(throws: ClipAudio.Failure.self) { try await ClipAudio.samples(of: video, track: 1) }
}

@Test func screenShortcutStaysItsOwn() throws {
    let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(settings.screenHotkey == .modifierChord(.fn, [.shift]))
    var keys = RecordingShortcuts(settings: settings)
    let fn: UInt64 = 1 << 23, shift: UInt64 = 1 << 17
    func press(_ code: Int, _ flags: UInt64, _ time: Double) -> HotkeyIntent? {
        keys.handle(.init(.flagsChanged, code: code, flags: flags, time: time), active: false).intent
    }
    #expect(press(63, fn, 1) == nil && press(56, fn | shift, 1.05) == nil && press(56, fn, 1.1) == nil && press(63, 0, 1.15) == .screen)
    // fn alone, which also stops the recording.
    #expect(press(63, fn, 2) == nil && press(63, 0, 2.1) == .toggle)
    var clash = settings
    clash.audioHotkey = settings.screenHotkey
    let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(clash))
    #expect(loaded.audioHotkey == clash.audioHotkey)
    #expect(Set([loaded.hotkey, loaded.audioHotkey, loaded.screenHotkey].map { "\($0)" }).count == 3)
}

@Test func clicksWithoutANameTakeTheTextBesideThem() async throws {
    let lines = [("Save changes", CGRect(x: 100, y: 50, width: 80, height: 14)), ("•", CGRect(x: 100, y: 90, width: 6, height: 6)),
                 ("Delete", CGRect(x: 100, y: 120, width: 40, height: 14))]
    #expect(ClickText.pick(lines, at: .init(x: 140, y: 57)) == .on("Save changes"))
    #expect(ClickText.pick(lines, at: .init(x: 103, y: 93)) == .near("Delete"))
    #expect(ClickText.pick(lines, at: .init(x: 400, y: 57)) == nil)
    let button = UnnamedClick(kind: "button", app: "Dia", window: nil), page = UnnamedClick(kind: nil, app: "Dia", window: "Mail")
    #expect(button.described(by: .on("Save")) == "\"Save\" button in Dia")
    #expect(button.described(by: .near("Save")) == "a button near \"Save\" in Dia")
    #expect(page.described(by: .near("Save")) == "near \"Save\" in Dia, window \"Mail\"")
    #expect(page.described(by: nil) == "somewhere in Dia, window \"Mail\"")
}

@Test(arguments: [1.0, 2.0]) func clickTextIsReadFromThePicture(scale: Double) async throws {
    let canvas = try #require(CGContext(data: nil, width: Int(1000 * scale), height: Int(700 * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    canvas.setFillColor(.white)
    canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
    canvas.scaleBy(x: scale, y: scale)
    let font = CTFontCreateUIFontForLanguage(.system, 14, nil)!
    for (words, top) in [("Publish draft", 100.0), ("Archive", 600)] {
        canvas.textPosition = CGPoint(x: 800, y: 700 - top)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.init(kCTFontAttributeName as String): font])), canvas)
    }
    let picture = try #require(canvas.makeImage())
    #expect(try await ClickText.read(picture, point: .init(x: 830 * scale, y: 96 * scale), scale: scale) == .on("Publish draft"))
    #expect(try await ClickText.read(picture, point: .init(x: 820 * scale, y: 640 * scale), scale: scale) == .near("Archive"))
    #expect(try await ClickText.read(picture, point: .init(x: 200 * scale, y: 350 * scale), scale: scale) == nil)
}

@Test func cleanedPhrasesKeepTheirTimes() {
    let phrases: [Clip.Notes.Phrase] = [.init(at: 0.3, text: "Um, when I open this,"), .init(at: 2, text: "Uh."), .init(at: 4.5, text: "it blinks.")]
    #expect(ClipSpeech.marked(phrases) == "[1] Um, when I open this, [2] Uh. [3] it blinks.")
    #expect(ClipSpeech.unmarked("[1] When I open this, [2] [3] it\nblinks.", of: phrases)
        == [.init(at: 0.3, text: "When I open this,"), .init(at: 4.5, text: "it blinks.")])
    for broken in ["[1] When I open this, it blinks.", "[2] a [1] b [3] c", "[1] a [2] b [3] c [4] d", "Sure! [1] a [2] b [3] c", "no marks"] {
        #expect(ClipSpeech.unmarked(broken, of: phrases) == nil)
    }
}

@Test func notesOfEarlierVersionsAreRead() throws {
    let old = try JSONDecoder().decode(Clip.Notes.self, from: Data(#"{"speech":[{"at":1,"text":"Hello"}],"clicks":[]}"#.utf8))
    #expect(old.speechState == .done && old.speech.count == 1)
    let timeline = try JSONDecoder().decode(Clip.Timeline.self, from: Data("""
    {"started_at":1,"seconds":5,"audio":[],"flickers":[],"scale":1,"displays":[{"at":0,"scale":1},{"at":3,"scale":1.2}]}
    """.utf8))
    #expect(timeline.scale(at: 2) == 1 && timeline.scale(at: 4) == 1.2)
}
