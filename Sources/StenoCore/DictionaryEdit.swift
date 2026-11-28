import Foundation

/// Command-line edits to the dictionary. Terms and sound-alikes match
/// case-insensitively with runs of whitespace treated as one space.
public enum DictionaryEdit {
    public enum Failure: LocalizedError, Equatable {
        case emptyTerm, notFound(String), aliasTaken(alias: String, term: String)
        public var errorDescription: String? {
            switch self {
            case .emptyTerm: "The term is empty."
            case .notFound(let term): "No dictionary entry for \(term)."
            case let .aliasTaken(alias, term): "\(alias) is already a sound-alike or spelling of \(term)."
            }
        }
    }

    /// Adds `term` with its sound-alikes, or merges the sound-alikes into the entry
    /// already spelled that way and adopts the new capitalization. Returns the entry.
    @discardableResult
    public static func add(term: String, soundsLike: [String], to entries: inout [DictionaryEntry]) throws -> DictionaryEntry {
        let term = clean(term)
        guard !term.isEmpty else { throw Failure.emptyTerm }
        let index = entries.firstIndex { key($0.term) == key(term) }
        for alias in soundsLike.map(clean) where !alias.isEmpty {
            if let other = entries.enumerated().first(where: { offset, entry in
                offset != index && (key(entry.term) == key(alias) || entry.soundsLike.contains { key($0) == key(alias) })
            }) { throw Failure.aliasTaken(alias: alias, term: other.element.term) }
        }
        var entry = index.map { entries[$0] } ?? DictionaryEntry()
        entry.term = term
        for alias in soundsLike.map(clean) where !alias.isEmpty && key(alias) != key(term)
            && !entry.soundsLike.contains(where: { key($0) == key(alias) }) {
            entry.soundsLike.append(alias)
        }
        if let index { entries[index] = entry } else { entries.append(entry) }
        return entry
    }

    /// Removes the entry for `term`, or only the given sound-alikes when there are
    /// any. Returns the entry as it was before the edit.
    @discardableResult
    public static func remove(term: String, soundsLike: [String] = [], from entries: inout [DictionaryEntry]) throws -> DictionaryEntry {
        guard let index = entries.firstIndex(where: { key($0.term) == key(term) }) else { throw Failure.notFound(clean(term)) }
        let before = entries[index]
        let aliases = Set(soundsLike.map(key).filter { !$0.isEmpty })
        if aliases.isEmpty { entries.remove(at: index); return before }
        for alias in aliases where !before.soundsLike.contains(where: { key($0) == alias }) {
            throw Failure.notFound("\(alias) under \(before.term)")
        }
        entries[index].soundsLike.removeAll { aliases.contains(key($0)) }
        return before
    }

    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func key(_ text: String) -> String { clean(text).lowercased() }
}
