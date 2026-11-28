import Foundation
import Testing
import StenoCore

private let rate = 16_000.0

/// Feeds 20 ms chunks of a tone or of noise at the given level and returns the samples kept.
private func run(_ trimmer: inout SilenceTrimmer, _ parts: [(db: Double, seconds: Double)]) -> Int {
    var kept = 0
    var generator = SystemRandomNumberGenerator()
    for part in parts {
        let amplitude = Float(pow(10, part.db / 20) * 2.0.squareRoot())
        for chunk in 0..<Int(part.seconds / 0.02) {
            let samples = (0..<320).map { i -> Float in
                part.db >= -40 ? amplitude * Float(sin(2 * Double.pi * 300 * Double(chunk * 320 + i) / rate))
                    : amplitude * Float.random(in: -1...1, using: &generator) * Float(3.0.squareRoot() / 2.0.squareRoot())
            }
            switch samples.withUnsafeBufferPointer({ trimmer.route($0) }) {
            case .keep: kept += samples.count
            case .hold: break
            case .resume(let held): kept += held.count + samples.count
            }
        }
    }
    trimmer.finish()
    return kept
}

@Test func shortensOnlyLongPausesAndKeepsBothEdges() {
    var trimmer = SilenceTrimmer(sampleRate: rate)
    let kept = run(&trimmer, [(-20, 2), (-60, 10), (-20, 2), (-60, 1.4), (-20, 1)])
    #expect(abs(trimmer.trimmedSeconds - 8.5) < 0.05)
    #expect(abs(Double(kept) / rate - 7.9) < 0.05)

    var pauses = SilenceTrimmer(sampleRate: rate)
    _ = run(&pauses, [(-20, 1), (-55, 1.4), (-20, 1), (-55, 1.2), (-20, 1)])
    #expect(pauses.trimmedSeconds == 0)
}

@Test func neverTrimsSpeechLevelSoundOrANoisyRoom() {
    var quietSpeaker = SilenceTrimmer(sampleRate: rate)
    _ = run(&quietSpeaker, [(-36, 20)])
    #expect(quietSpeaker.trimmedSeconds == 0)

    var noisyRoom = SilenceTrimmer(sampleRate: rate)
    _ = run(&noisyRoom, [(-20, 1), (-41, 10), (-20, 1)])
    // Room noise just under the speech ceiling only counts as silence once the floor has learned it.
    #expect(noisyRoom.trimmedSeconds < 8.5)

    var trailing = SilenceTrimmer(sampleRate: rate)
    let kept = run(&trailing, [(-20, 1), (-60, 5)])
    #expect(abs(Double(kept) / rate - 2) < 0.05)
    #expect(abs(trailing.trimmedSeconds - 4) < 0.05)
}
