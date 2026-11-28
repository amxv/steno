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

@Test func stationaryBarsVaryWithFrequencyAtEqualVolumeAndCollapseInSilence() throws {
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
    #expect(low.barHeights[3] > high.barHeights[3] + 1)
    #expect(high.barHeights[8] > low.barHeights[8] + 1)
    #expect(try measure(0, loud: false).barHeights == SpeechMeter.quiet.barHeights)
    _ = try writer.finish()
}

@Test func capsTheFileAtTenMinutesOfCapturedAudio() throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AudioFileWriter(url: url)
    let input = try buffer(rate: 16_000, channels: 1, seconds: 7, loud: false)
    for _ in 0..<85 { #expect(try !writer.append(input).reachedLimit) }
    #expect(try writer.append(input).reachedLimit)
    #expect(try writer.append(input).duration == 600)
    #expect(try writer.finish().duration == 600)
    #expect(abs(Double(try AVAudioFile(forReading: url).length) / 16_000 - 600) < 0.1)
}
