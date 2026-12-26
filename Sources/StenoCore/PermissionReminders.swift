/// How to say that a permission is missing: with what to do about it, or in a few words.
public enum Reminder: Equatable, Sendable { case full, brief }

/// Some people leave a permission off on purpose. steno explains each one in full once while it runs,
/// and after that only mentions it. A permission that was on in between is explained again.
public struct PermissionReminders: Sendable {
    private var told: Set<SystemPage> = []
    public init() {}

    /// Nil when nothing is missing. Ask only when the answer is shown, because it counts as told.
    public mutating func remind(of page: SystemPage, granted: Bool) -> Reminder? {
        guard !granted else {
            told.remove(page)
            return nil
        }
        return told.insert(page).inserted ? .full : .brief
    }
}

extension Problem {
    /// Shown as the recording starts, while the user can still start over.
    public static let noMicrophone = Problem(
        "Microphone access is off, so this recording won't have your words.", missing: .microphone, then: "record again")
}

/// What to show when a screen recording is done.
public enum ClipNotice: Equatable, Sendable {
    case done(String), problem(Problem)

    public enum Delivery: Equatable, Sendable {
        /// `copied` has a reminder if steno wasn't allowed to paste.
        case pasted, copied(Reminder? = nil), downloaded, downloadFailed(Problem)
    }
    /// `none` without a microphone, `late` while they are still transcribed.
    public enum Words: Equatable, Sendable { case none, included, late, failed(String) }

    public init(_ delivery: Delivery, length: String, words: Words) {
        if case .downloadFailed(let problem) = delivery {
            self = .problem(Problem("Could not save to Downloads. The clip is in ~/\u{2060}Movies/\u{2060}steno.\n\(problem.text)", page: problem.page))
            return
        }
        let downloaded = delivery == .downloaded
        if case .failed(let reason) = words {
            self = .problem(Problem("\(downloaded ? "Saved to Downloads, copied" : "Copied") without your words. \(reason)"))
            return
        }
        var text = "\(delivery == .pasted ? "Pasted" : downloaded ? "Saved to Downloads" : "Copied"), \(length)"
        if words == .none { text += ", no microphone" }
        let late = words == .late ? ". Your words will be on the clipboard" : ""
        switch delivery {
        case .copied(.full):
            self = .problem(Problem("\(text). steno isn't allowed to paste it\(late).", missing: .accessibility))
        case .copied(.brief): self = .done("\(text), Accessibility is off\(late)")
        default: self = .done(text + late)
        }
    }
}
