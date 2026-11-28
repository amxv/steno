import Testing
@testable import StenoCore

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

@Test func recordingPalettesAvoidMuddyHuesAndKeepTheRingNearTheCircle() {
    var generator = SeededGenerator(state: 7)
    for _ in 0..<500 {
        let palette = RecordingPalette.random(avoiding: nil, using: &generator)
        let ring = palette.ring
        for shade in [palette.start, palette.end, ring] {
            #expect((0..<360).contains(shade.hue))
            #expect(!RecordingPalette.avoidedHues.contains(shade.hue))
        }
        #expect(ring != palette.start && ring != palette.end)
        #expect(RecordingPalette.distance(ring.hue, palette.start.hue) <= 35)
        #expect(RecordingPalette.distance(ring.hue, palette.end.hue) <= 35)
    }
}

@Test func eachRecordingGetsAClearlyDifferentHueFromTheLast() {
    var generator = SeededGenerator(state: 11)
    var previous = RecordingPalette.random(avoiding: nil, using: &generator)
    for _ in 0..<500 {
        let next = RecordingPalette.random(avoiding: previous, using: &generator)
        #expect(RecordingPalette.distance(next.hue, previous.hue) >= 50)
        previous = next
    }
}

@Test func waveformRingGivesEachPartItsOwnBandsAndRestsInSilence() {
    #expect(WaveformRing.levels(bands: SpeechMeter.quiet.bands, bars: 32).allSatisfy { $0 == 0 })
    #expect(WaveformRing.levels(bands: [], bars: 4) == [0, 0, 0, 0])

    var bands = [Double](repeating: 0, count: 16)
    bands[4] = 0.8
    let levels = WaveformRing.levels(bands: bands, bars: 32)
    #expect(levels.count == 32)
    #expect(levels[8] == 0.8)
    #expect(levels[7] == 0.4 && levels[9] == 0.4)
    #expect(levels.enumerated().allSatisfy { (7...9).contains($0.offset) || $0.element == 0 })

    // The last band blends into the first across the top, and values stay within 0...1.
    #expect(WaveformRing.levels(bands: [1, 0, 0, 0.5], bars: 8) == [1, 0.5, 0, 0, 0, 0.25, 0.5, 0.75])
    #expect(WaveformRing.levels(bands: [2, -1], bars: 2) == [1, 0])
}
