import Foundation

/// Runs cleanup on a dictation. A long transcript is split at sentence ends into
/// chunks that are cleaned concurrently. The fast cleanup model edits short
/// passages more thoroughly than long ones, and parallel chunks finish sooner.
/// Each chunk has its own guard, so a rejected chunk falls back to its own text.
public enum CleanupRunner {
    /// Transcripts up to this many words go to the model in one request.
    static let singleRequestWords = 120
    static let chunkWords = 90
    static let maxChunks = 8

    public static func run(_ text: String,
                           operation: @escaping @Sendable (String) async throws -> String) async throws -> CleanupResult {
        let chunks = split(CleanupPrompt.normalize(text))
        guard chunks.count > 1 else {
            return try await CleanupGuard.run(input: text, isolation: nil) { try await operation(text) }
        }
        let results = try await withThrowingTaskGroup(of: (Int, CleanupResult).self) { group in
            for (index, chunk) in chunks.enumerated() {
                group.addTask {
                    (index, try await CleanupGuard.run(input: chunk, isolation: nil) { try await operation(chunk) })
                }
            }
            var ordered = [CleanupResult?](repeating: nil, count: chunks.count)
            for try await (index, result) in group { ordered[index] = result }
            return ordered.compactMap(\.self)
        }
        guard let failure = results.first(where: { $0.outcome != .completed }) else {
            return CleanupResult(text: results.map(\.text).joined(separator: " "), skippedReason: nil, outcome: .completed)
        }
        // Deliver the original text when nothing was cleaned, as for a single request.
        let cleaned = results.contains { $0.outcome == .completed }
        return CleanupResult(text: cleaned ? results.map(\.text).joined(separator: " ") : text,
                             skippedReason: failure.skippedReason, outcome: failure.outcome,
                             rejectedOutput: rejected(results))
    }

    /// Every rejected chunk reply, labeled by chunk, or nil when the guard rejected none.
    static func rejected(_ results: [CleanupResult]) -> String? {
        let parts = results.enumerated().compactMap { index, result in
            result.rejectedOutput.map { "[chunk \(index + 1) of \(results.count)] \($0)" }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Splits at sentence ends into chunks of about `chunkWords` words. A short
    /// sentence stays with the one before it, since it is often a fragment that a
    /// pause split off. Text without sentence punctuation stays whole.
    static func split(_ text: String) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > singleRequestWords else { return [text] }
        let target = max(chunkWords, words.count / maxChunks + 1)
        var sentences: [[Substring]] = [[]]
        for word in words {
            sentences[sentences.count - 1].append(word)
            let ending = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"')]”’"))
            if let last = ending.last, ".?!".contains(last) { sentences.append([]) }
        }
        var chunks: [[Substring]] = []
        for sentence in sentences where !sentence.isEmpty {
            if let last = chunks.indices.last, chunks[last].count < target || sentence.count < 5 {
                chunks[last] += sentence
            } else {
                chunks.append(sentence)
            }
        }
        // Fold a short tail into the previous chunk rather than send it alone.
        if chunks.count > 1, chunks[chunks.count - 1].count < target / 2 {
            let tail = chunks.removeLast()
            chunks[chunks.count - 1] += tail
        }
        return chunks.map { $0.joined(separator: " ") }
    }
}
