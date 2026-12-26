import AppKit
import OSLog
import StenoCore

/// Brings an open steno to the version an update installed.
///
/// Once nothing is going on, it opens the new version beside itself. That one loads, asks to take over and
/// waits for the instance lock, and only then does this one quit. So there is always a steno that works, and
/// something the user starts in the meantime wins: this one refuses, the new one ends and it is tried again.
final class UpdateRestart {
    /// So that a message or a pause between two dictations isn't taken for the end of the work.
    private static let quiet = Duration.seconds(3)
    private static let patience = Duration.seconds(30), pause = Duration.seconds(3600)
    private static let log = Logger(subsystem: "com.amxv.steno", category: "update")

    private let own: OwnBundle
    private let isIdle: () -> Bool
    private let onFailure: () -> Void
    private var idleSince: ContinuousClock.Instant?
    private var openedAt: ContinuousClock.Instant?
    /// Times the new version was opened and didn't ask to take over.
    private var unanswered = 0

    init(own: OwnBundle, isIdle: @escaping () -> Bool, onFailure: @escaping () -> Void) {
        self.own = own
        self.isIdle = isIdle
        self.onFailure = onFailure
    }

    /// Called every two seconds.
    func check() {
        guard own.isReplaced(), isIdle() else { return idleSince = nil }
        let now = ContinuousClock.now, since = idleSince ?? now
        idleSince = since
        guard now - since >= Self.quiet else { return }
        if let openedAt {
            // This one still works, so there is no hurry after a few times.
            guard now - openedAt >= (unanswered < 3 ? Self.patience : Self.pause) else { return }
            unanswered += 1
            Self.log.error("The new version did not take over, \(self.unanswered, privacy: .public) times")
            if unanswered == 3 { onFailure() }
        }
        openedAt = now
        Self.log.info("Replaced by an update, opening the new version")
        let bundle = own.url
        DispatchQueue.global(qos: .utility).async { _ = HandOver.open(bundle, arguments: ["--take-over"]) }
    }

    /// Answers the new version. After a yes this steno has to quit.
    func mayTakeOver() -> Bool {
        openedAt = nil
        unanswered = 0
        guard own.isReplaced(), isIdle() else {
            idleSince = nil
            Self.log.info("In use, the new version has to wait")
            return false
        }
        Self.log.info("Handing over to the new version")
        return true
    }

    enum Answer { case yes, inUse, nobody }

    /// The new version's side, before it takes the lock.
    static func ask() -> Answer {
        guard let command = RecordingCommand(action: .takeOver), let reply = try? RecordingSocket.send(command) else { return .nobody }
        return reply.state == "failed" ? .inUse : .yes
    }
}
