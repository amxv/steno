import AVFAudio
import Testing
import StenoCore

private func buffer(rate: Double, channels: AVAudioChannelCount, seconds: Double, loud: Bool, hz: Double = 440) throws -> AVAudioPCMBuffer {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
    let frames = AVAudioFrameCount(rate * seconds)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    for channel in 0..<Int(channels) {
        let samples = buffer.floatChannelData![channel]
        for i in 0..<Int(frames) {
            samples[i] = loud ? Float(0.75 * sin(2 * Double.pi * hz * Double(i) / rate)) : 0
        }
    }
    return buffer
}

@Test func writesPlayableMonoAACAndMetersNativeFormats() throws {
    for (rate, channels): (Double, AVAudioChannelCount) in [(48_000, 2), (44_100, 1)] {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AudioFileWriter(url: url)
        let loud = try buffer(rate: rate, channels: channels, seconds: 0.2, loud: true)
        let silent = try buffer(rate: rate, channels: channels, seconds: 0.2, loud: false)
        var levels: [Double] = []
        for input in [loud, loud, loud, silent, silent] {
            if let value = try writer.append(input).level { levels.append(value) }
        }
        let recording = try writer.finish()
        #expect(abs(recording.duration - 1) < 0.01)
        #expect(try #require(levels.first) > 0.8)
        #expect(try #require(levels.last) < 0.05)
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
        #expect(file.processingFormat.channelCount == 1)
        #expect(file.processingFormat.sampleRate == 16_000)
        #expect(abs(Double(file.length) / 16_000 - 1) < 0.1)
        let result = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1600))
        try file.read(into: result)
        #expect(result.frameLength == 1600)
        #expect(UnsafeBufferPointer(start: result.floatChannelData![0], count: 1600).contains { abs($0) > 0.1 })
    }
}

@Test func meterBandsVaryWithFrequencyAtEqualVolumeAndCollapseInSilence() throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AudioFileWriter(url: url)
    func measure(_ hz: Double, loud: Bool = true) throws -> SpeechMeter {
        let input = try buffer(rate: 16_000, channels: 1, seconds: 0.2, loud: loud, hz: hz)
        return try #require(writer.append(input).meter)
    }
    let low = try measure(375)
    let high = try measure(2320)
    #expect(abs(low.level - high.level) < 0.02)
    #expect(low.bands[5] > high.bands[5] + 0.1)
    #expect(high.bands[12] > low.bands[12] + 0.1)
    #expect(low.bands.allSatisfy { (0...1).contains($0) })
    #expect(try measure(0, loud: false).bands == SpeechMeter.quiet.bands)
    _ = try writer.finish()
}

@Test func capsTheFileAtTenMinutesOfCapturedAudio() throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AudioFileWriter(url: url, trimSilence: false)
    let input = try buffer(rate: 16_000, channels: 1, seconds: 7, loud: false)
    for _ in 0..<85 { #expect(try !writer.append(input).reachedLimit) }
    #expect(try writer.append(input).reachedLimit)
    #expect(try writer.append(input).duration == 600)
    #expect(try writer.finish().duration == 600)
    #expect(abs(Double(try AVAudioFile(forReading: url).length) / 16_000 - 600) < 0.1)
}

@Test func trimsLongPausesAndKeepsAnUntrimmedOriginal() throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
    let originalURL = URL.temporaryDirectory.appending(path: "\(UUID())-original.m4a")
    defer { for file in [url, originalURL] { try? FileManager.default.removeItem(at: file) } }
    let writer = try AudioFileWriter(url: url, originalURL: originalURL)
    let speech = try buffer(rate: 48_000, channels: 1, seconds: 0.1, loud: true)
    let silence = try buffer(rate: 48_000, channels: 1, seconds: 0.1, loud: false)
    var levels: [Double] = []
    // 2 s of speech, a 10 s pause, 2 s of speech, a 1 s pause, then 1 s of speech.
    for (input, count) in [(speech, 20), (silence, 100), (speech, 20), (silence, 10), (speech, 10)] {
        for _ in 0..<count { if let level = try writer.append(input).level { levels.append(level) } }
    }
    let recording = try writer.finish()
    #expect(abs(recording.duration - 16) < 0.01)
    // About 1.5 s of the long pause stays, at the granularity of the 0.1 s input buffers.
    #expect(abs(recording.trimmedSeconds - 8.45) < 0.1)
    #expect(recording.originalFile == originalURL)
    #expect(levels.count > 140) // The meter keeps running through the trimmed pause.
    #expect(abs(Double(try AVAudioFile(forReading: url).length) / 16_000 - (16 - recording.trimmedSeconds)) < 0.1)
    #expect(abs(Double(try AVAudioFile(forReading: originalURL).length) / 16_000 - 16) < 0.1)
}

@Test func keepsRealSpeechAndTrimsAThinkingPauseInsideIt() throws {
    let clip = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/transcription-test.m4a")
    let source = try AVAudioFile(forReading: clip.standardizedFileURL)
    let speech = try #require(AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length)))
    try source.read(into: speech)
    let rate = source.processingFormat.sampleRate
    // Room noise around -60 dBFS, as a quiet microphone records it.
    let noise = try buffer(rate: rate, channels: source.processingFormat.channelCount, seconds: 0.1, loud: false)
    for channel in 0..<Int(noise.format.channelCount) {
        for i in 0..<Int(noise.frameLength) { noise.floatChannelData![channel][i] = Float.random(in: -0.0017...0.0017) }
    }
    func record(pause: Int) throws -> RecordedAudio {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AudioFileWriter(url: url)
        let half = Int(speech.frameLength) / 2
        for (start, end) in [(0, half), (half, Int(speech.frameLength))] {
            var offset = start
            while offset < end {
                let count = min(1024, end - offset)
                let chunk = try #require(AVAudioPCMBuffer(pcmFormat: speech.format, frameCapacity: AVAudioFrameCount(count)))
                for channel in 0..<Int(speech.format.channelCount) {
                    chunk.floatChannelData![channel].update(from: speech.floatChannelData![channel] + offset, count: count)
                }
                chunk.frameLength = AVAudioFrameCount(count)
                _ = try writer.append(chunk)
                offset += count
            }
            if start == 0 { for _ in 0..<pause { _ = try writer.append(noise) } }
        }
        return try writer.finish()
    }
    let plain = try record(pause: 0)
    #expect(plain.trimmedSeconds < 0.6)
    let paused = try record(pause: 80)
    #expect(paused.trimmedSeconds > 6 && paused.trimmedSeconds < 8)
}
