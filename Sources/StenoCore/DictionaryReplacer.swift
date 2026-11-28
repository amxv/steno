import Foundation

public struct DictionaryReplacer: Sendable {
    private struct Rule: Sendable {
        let pattern: NSRegularExpression
        let term: String
    }
    private let rules: [Rule]

    public init(entries: [DictionaryEntry]) {
        // Canonical spellings win ties with aliases. Otherwise preserve dictionary order.
        let valid = entries.filter { !$0.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var variants = valid.map { (phrase: $0.term, term: $0.term) }
        for entry in valid {
            variants += entry.soundsLike.map { ($0, entry.term) }
        }
        var seen = Set<String>()
        rules = variants.sorted { $0.phrase.count > $1.phrase.count }.compactMap { variant in
            let words = variant.phrase.split(whereSeparator: \.isWhitespace)
            let spelling = words.joined(separator: " ").lowercased()
            guard !words.isEmpty, seen.insert(spelling).inserted else { return nil }
            let literal = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
            // A lookahead also finds overlapping occurrences of this phrase, in case a
            // longer rule already claimed only the first occurrence.
            let pattern = #"(?<![\p{L}\p{M}\p{N}_])(?=("# + literal + #")(?![\p{L}\p{M}\p{N}_]))"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            return Rule(pattern: regex, term: variant.term)
        } + valid.compactMap(Self.splitRule)
    }

    /// The recognizer often splits a compound name into words ("paper trail" for
    /// Papertrail). A one-word term of six or more letters and digits also matches
    /// with single spaces between its characters. These rules run after the
    /// explicit ones, so a listed sound-alike always wins.
    private static func splitRule(_ entry: DictionaryEntry) -> Rule? {
        let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 6, term.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        let letters = term.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[ \\t]?")
        let pattern = #"(?<![\p{L}\p{M}\p{N}_])(?=("# + letters + #")(?![\p{L}\p{M}\p{N}_]))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        return Rule(pattern: regex, term: entry.term)
    }

    public func apply(to text: String) -> String {
        guard !rules.isEmpty, !text.isEmpty else { return text }
        let whole = NSRange(text.startIndex..., in: text)
        var occupied = IndexSet()
        var replacements: [(NSRange, String)] = []
        // Match the original text once per rule, so an inserted spelling cannot be replaced again.
        for rule in rules {
            rule.pattern.enumerateMatches(in: text, range: whole) { match, _, _ in
                guard let match else { return }
                let span = match.range(at: 1)
                let range = span.location..<NSMaxRange(span)
                guard !occupied.intersects(integersIn: range) else { return }
                occupied.insert(integersIn: range)
                replacements.append((span, rule.term))
            }
        }
        let result = NSMutableString(string: text)
        for (range, term) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            result.replaceCharacters(in: range, with: term)
        }
        return result as String
    }
}
