import Foundation

public struct CleanupResult: Sendable {
    public let text: String
    public let skippedReason: String?
    public enum Outcome: String, Sendable { case completed, guardRejected, providerError, timeout }
    public let outcome: Outcome
    /// The model's reply when the guard rejected it, kept for developer capture.
    public let rejectedOutput: String?

    public init(text: String, skippedReason: String?, outcome: Outcome, rejectedOutput: String? = nil) {
        self.text = text
        self.skippedReason = skippedReason
        self.outcome = outcome
        self.rejectedOutput = rejectedOutput
    }
}

public enum CleanupGuard {
    public static func accepts(_ output: String, for input: String) -> Bool {
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              output.range(of: #"</?(?:transcript|screen_terms)\b"#, options: [.regularExpression, .caseInsensitive]) == nil,
              Double(output.count) <= Double(input.count) * 1.6 + 40 else { return false }
        let words = input.split(whereSeparator: \.isWhitespace).count
        return words < 40 || Double(output.split(whereSeparator: \.isWhitespace).count) >= 0.6 * Double(words)
    }

    public static func run(input: String, isolation: isolated (any Actor)? = #isolation,
                           operation: () async throws -> String) async throws -> CleanupResult {
        do {
            let candidate = try await operation().trimmingCharacters(in: .whitespacesAndNewlines)
            try Task.checkCancellation()
            guard accepts(candidate, for: input) else {
                return CleanupResult(text: input, skippedReason: "The cleanup response failed the text checks.", outcome: .guardRejected,
                                     rejectedOutput: candidate)
            }
            return CleanupResult(text: candidate, skippedReason: nil, outcome: .completed)
        } catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            return CleanupResult(text: input, skippedReason: error.localizedDescription,
                                 outcome: (error as? ProviderError) == .timeout ? .timeout : .providerError)
        }
    }
}
