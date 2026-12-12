import AVFAudio
import Foundation
import StenoCore
import Synchronization
import Testing

@Test func mixedCaptureRequiresOptIn() throws {
    var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    #expect(!settings.includeSystemAudio)
    settings.includeSystemAudio = true
    let saved = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(AppSettings.self, from: saved).includeSystemAudio)
}

/// Orthogonal square waves make each source's contribution measurable after mixing.
@Test func mixAdaptsToBothVoicesAndBoundsOverlaps() throws {
    let rate = 48_000
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
    pcm.frameLength = AVAudioFrameCount(rate)
    let output = Mutex<[[Float]]>([])
    let input = try MixedAudioInput(rate: Double(rate), micStreams: 1, capacity: AVAudioFrameCount(rate),
        receive: { buffer, _ in
            output.withLock { $0.append(Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))) }
        }, failed: { Issue.record("Valid streams rejected") })
    func wave(_ i: Int, _ halfPeriod: Int) -> Float { (i / halfPeriod).isMultiple(of: 2) ? 1 : -1 }
    for (mic, playback): (Float, Float) in [(0.03, 0.8), (0.9, 0.03), (1, 1), (0, 0), (0.0005, 0)] {
        for i in 0..<rate {
            pcm.floatChannelData![0][i] = mic * wave(i, 48)
            pcm.floatChannelData![1][i] = playback * wave(i, 24)
        }
        input.push(pcm.audioBufferList, hostTime: 0)
    }
    input.finish()
    let chunks = output.withLock { $0 }
    try #require(chunks.count == 5)
    for chunk in chunks.prefix(2) {
        func level(_ period: Int) -> Float {
            var sum: Float = 0
            for i in (rate - 4800)..<rate { sum += chunk[i] * wave(i, period) }
            return sum / 4800
        }
        #expect(level(48) > 0.08)
        #expect(level(24) > 0.08)
        #expect(max(level(24), level(48)) < 1.5 * min(level(24), level(48)))
    }
    #expect(chunks[2].allSatisfy { abs($0) < 0.921 })
    #expect(chunks[3].allSatisfy { $0 == 0 })
    #expect(chunks[4].allSatisfy { abs($0) <= 0.00051 })
}

@Test func missingTapFailsInsteadOfSilentlyRecordingOnlyTheMic() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
    pcm.frameLength = 512
    let rejected = Mutex(false)
    let input = try MixedAudioInput(rate: 48_000, micStreams: 1, capacity: 512,
        receive: { _, _ in Issue.record("Missing tap was accepted") }, failed: { rejected.withLock { $0 = true } })
    input.push(pcm.audioBufferList, hostTime: 0)
    input.finish()
    #expect(rejected.withLock { $0 })
}
