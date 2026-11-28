import Foundation

/// Picks the names and identifiers out of a window's text that a speech model is
/// likely to misspell: identifiers (`snake_case`, `kebab-case`, `check:all`,
/// `config.yaml`, camelCase, letters with digits), versioned names ("Sonnet 5.5"),
/// runs of two or three capitalized words ("Premier Caterpillar") and single words
/// the spell checker doesn't know ("Roboflow"). The most frequent come first.
public enum ScreenTerms {
    public static let maxTerms = 150
    public static let maxCharacters = 2500
    /// Plain words sent to the spell checker, at most.
    static let maxPlainWords = 3000

    // Regex isn't Sendable, so each call builds its own.
    private static var token: Regex<Substring> { /[A-Za-z][A-Za-z0-9]*(?:['’][A-Za-z]+)?(?:[.\-_:][A-Za-z0-9]+)*/ }
    /// Interface verbs and sentence openers that start capitalized runs without naming anything.
    private static let openers: Set<String> = [
        "A", "An", "And", "Are", "Add", "But", "Close", "Collapse", "Copy", "Did", "Do", "Expand", "Follow", "For", "Hide",
        "I", "If", "In", "Is", "It", "Kill", "New", "No", "Not", "Of", "On", "Open", "Or", "Run", "Select", "Show", "So",
        "Stop", "That", "The", "These", "This", "To", "Use", "We", "What", "When", "Which", "Yes", "You"
    ]

    /// The plain words in `lines`, once each in order of appearance, for the caller
    /// to check with a spell checker. Identifiers are left out; they are kept anyway.
    public static func plainWords(_ lines: [String]) -> [String] {
        let token = token
        var seen = Set<String>()
        var words: [String] = []
        for line in lines {
            for match in line.matches(of: token) where !afterAt(match.range, in: line) {
                let word = String(match.output)
                guard word.count >= 3, word.count <= 32, word.allSatisfy(\.isLetter), seen.insert(word).inserted else { continue }
                words.append(word)
                if words.count >= maxPlainWords { return words }
            }
        }
        return words
    }

    /// The terms in `lines`, most frequent first. `unknown` holds the plain words the
    /// spell checker flagged, compared without case.
    public static func extract(_ lines: [String], unknown: Set<String>, limit: Int = maxTerms,
                               characters: Int = maxCharacters) -> [String] {
        let unknown = Set(unknown.map { $0.lowercased() })
        let token = token
        let versioned = /\b([A-Z][A-Za-z]+ \d+(?:\.\d+)+)\b/
        let titleRun = /\b([A-Z][a-z]+(?: [A-Z][a-z]+){1,2})\b/
        var count: [String: Int] = [:]
        var order: [String] = []
        func add(_ term: String) {
            if count[term] == nil { order.append(term) }
            count[term, default: 0] += 1
        }
        for line in lines {
            for match in line.matches(of: versioned) { add(String(match.output.1)) }
            for match in line.matches(of: titleRun) {
                let phrase = String(match.output.1)
                if let first = phrase.split(separator: " ").first, openers.contains(String(first)) { continue }
                add(phrase)
            }
            for match in line.matches(of: token) where !afterAt(match.range, in: line) {
                let word = String(match.output).trimmingCharacters(in: CharacterSet(charactersIn: ".:-_"))
                if keeps(word, unknown: unknown) { add(word) }
            }
        }
        let first = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let ranked = order.sorted { (count[$0]!, -first[$0]!) > (count[$1]!, -first[$1]!) }
        var terms: [String] = []
        var seen = Set<String>()
        var used = 0
        for term in ranked where terms.count < limit {
            guard seen.insert(term.lowercased()).inserted, used + term.count + 2 <= characters else { continue }
            terms.append(term)
            used += term.count + 2
        }
        return terms
    }

    /// True for the domain of an email address or a handle, which are left out.
    private static func afterAt(_ range: Range<String.Index>, in line: String) -> Bool {
        range.lowerBound > line.startIndex && line[line.index(before: range.lowerBound)] == "@"
    }

    private static func keeps(_ word: String, unknown: Set<String>) -> Bool {
        guard word.count >= 3, word.count <= 32, !word.contains("'"), !word.contains("’") else { return false }
        // Commit hashes and other hex IDs are never spoken.
        if word.count >= 7, word.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) { return false }
        let characters = Array(word)
        let identifier = characters.indices.dropFirst().dropLast().contains { i in
            "_:-.".contains(characters[i]) && characters[i - 1].isLetterOrDigit && characters[i + 1].isLetterOrDigit
        }
        let camel = word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase)
        let digits = word.contains(where: \.isNumber) && word.contains(where: \.isLetter)
        return identifier || camel || digits || unknown.contains(word.lowercased())
    }
}

private extension Character {
    var isLetterOrDigit: Bool { isLetter || isNumber }
}
