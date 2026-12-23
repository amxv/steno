import Foundation

/// Cleans everything said in a clip with one request, as cleanup needs the sentences around a
/// phrase. Marks keep the phrases apart, so that each one stays at its time.
public enum ClipSpeech {
    /// Goes before the user's own instructions.
    public static let rule = """
        The transcript is spoken over a screen recording. Marks such as [3] stand for moments in it. Keep every mark, once and in \
        order, each before the words that were said after it. If only filler follows a mark, keep the mark alone. Never move words \
        across a mark.
        """

    public static func marked(_ phrases: [Clip.Notes.Phrase]) -> String {
        phrases.enumerated().map { "[\($0.offset + 1)] \($0.element.text)" }.joined(separator: " ")
    }

    /// The cleaned phrases without those that were only filler. Nil if a mark is missing or moved.
    public static func unmarked(_ text: String, of phrases: [Clip.Notes.Phrase]) -> [Clip.Notes.Phrase]? {
        let marks = text.matches(of: /\[(\d+)\]/)
        guard marks.compactMap({ Int($0.output.1) }) == Array(1...max(phrases.count, 1)), marks.count == phrases.count,
              text[..<marks[0].range.lowerBound].allSatisfy(\.isWhitespace) else { return nil }
        return phrases.indices.compactMap { index in
            let end = index + 1 < marks.count ? marks[index + 1].range.lowerBound : text.endIndex
            let words = text[marks[index].range.upperBound..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return words.contains { $0.isLetter || $0.isNumber } ? .init(at: phrases[index].at, text: words) : nil
        }
    }
}
