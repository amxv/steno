import Foundation

/// Finds phrases in a recording by the pauses between them. Transcription models answer with
/// text only, so a phrase's place in the recording is what gives its words a time.
public enum SpeechSplitter {
    static let frame = 0.02
    /// A pause this long ends a phrase.
    static let pause = 0.6
    static let shortest = 0.2
    /// Longer phrases are cut at their quietest moment.
    static let longest = 20.0
    /// Kept around a phrase, for soft beginnings and endings.
    static let lead = 0.15, tail = 0.25

    /// Ranges of samples, in order and without overlap.
    public static func phrases(_ samples: [Float], rate: Double) -> [Range<Int>] {
        let size = Int(frame * rate)
        guard size > 0, samples.count >= size else { return [] }
        let levels = stride(from: 0, through: samples.count - size, by: size).map { start -> Double in
            let power = samples[start..<start + size].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(size)
            return 10 * log10(max(power, 1e-10))
        }
        // The room's own noise is what the quietest tenth of the recording sounds like. Digital silence is
        // no room but a microphone that is off, and would make any noise pass for speech.
        let room = levels.filter { $0 > -90 }.sorted()
        guard !room.isEmpty else { return [] }
        let floor = room[room.count / 10]
        let threshold = min(max(floor + 10, -50), -32)
        var found: [Range<Int>] = []
        for (index, level) in levels.enumerated() where level > threshold {
            if let last = found.last, Double(index - last.upperBound) * frame < pause {
                found[found.count - 1] = last.lowerBound..<index + 1
            } else {
                found.append(index..<index + 1)
            }
        }
        found = found.filter { Double($0.count) * frame >= shortest }.flatMap { cut($0, levels: levels) }
        let before = Int(lead / frame), after = Int(tail / frame)
        var end = 0
        return found.enumerated().map { index, range in
            let next = index + 1 < found.count ? found[index + 1].lowerBound : levels.count
            let start = max(end, range.lowerBound - before)
            end = min(next, range.upperBound + after)
            return start * size..<(end == levels.count ? samples.count : end * size)
        }
    }

    private static func cut(_ range: Range<Int>, levels: [Double]) -> [Range<Int>] {
        guard Double(range.count) * frame > longest else { return [range] }
        // In the second half of what is allowed, so that no part gets very short.
        let most = Int(longest / frame)
        let window = range.lowerBound + most / 2..<range.lowerBound + most
        let quietest = window.min { levels[$0] < levels[$1] }!
        return [range.lowerBound..<quietest] + cut(quietest..<range.upperBound, levels: levels)
    }
}
