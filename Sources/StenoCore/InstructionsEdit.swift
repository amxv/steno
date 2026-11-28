import Foundation

/// Command-line edits to the custom cleanup instructions. Each line is one rule.
/// Rules match without case and with runs of whitespace treated as one space.
public enum InstructionsEdit {
    public enum Failure: LocalizedError, Equatable {
        case empty, notFound(String), ambiguous(String)
        public var errorDescription: String? {
            switch self {
            case .empty: "The instruction is empty."
            case .notFound(let rule): "No custom instruction contains \"\(rule)\". Run `steno instructions` to see them."
            case .ambiguous(let rule): "\"\(rule)\" appears more than once. Pass a longer passage or the whole line."
            }
        }
    }

    /// The rules, one per non-blank line.
    public static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Adds `rule` on its own line. Returns false, changing nothing, when an
    /// identical rule is already there.
    @discardableResult
    public static func append(_ rule: String, to text: inout String) throws -> Bool {
        let rule = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rule.isEmpty else { throw Failure.empty }
        guard !lines(text).contains(where: { key($0) == key(rule) }) else { return false }
        let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = current.isEmpty ? rule : current + "\n" + rule
        return true
    }

    /// Removes every line that is `rule`, or else the one place in the text where
    /// `rule` appears inside a line. Fails when it is absent or appears more than once.
    public static func remove(_ rule: String, from text: inout String) throws {
        let rule = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rule.isEmpty else { throw Failure.empty }
        var rows = text.components(separatedBy: .newlines)
        if rows.contains(where: { key($0) == key(rule) }) {
            rows.removeAll { key($0) == key(rule) }
            text = tidy(rows)
            return
        }
        let source = text as NSString
        var matches: [NSRange] = []
        var searched = NSRange(location: 0, length: source.length)
        while matches.count < 2 {
            let found = source.range(of: rule, options: .caseInsensitive, range: searched)
            guard found.location != NSNotFound else { break }
            matches.append(found)
            let next = found.location + found.length
            searched = NSRange(location: next, length: source.length - next)
        }
        guard let match = matches.first else { throw Failure.notFound(rule) }
        guard matches.count == 1 else { throw Failure.ambiguous(rule) }
        rows = source.replacingCharacters(in: match, with: "").components(separatedBy: .newlines)
        text = tidy(rows.map { $0.replacing(/\ {2,}/, with: " ") })
    }

    /// Trims each line, drops lines left empty by a removal and keeps at most one blank line in a row.
    private static func tidy(_ rows: [String]) -> String {
        var kept: [String] = []
        for row in rows.map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if row.isEmpty, kept.last?.isEmpty ?? true { continue }
            kept.append(row)
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func key(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
