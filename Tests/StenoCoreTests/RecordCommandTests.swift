import Foundation
import StenoCore
import Synchronization
import Testing

@MainActor private final class Replies {
    var all: [RecordingReply] = []
    lazy var reply: RecordingControl.Reply = { [weak self] in self?.all.append($0) }
}

@Test func commandsRejectSecondsOutsideATimedStart() {
    #expect(RecordingCommand(action: .start, seconds: 30) != nil)
    #expect(RecordingCommand(action: .start, seconds: 0) == nil)
    #expect(RecordingCommand(action: .start, seconds: 1200) == nil)
    #expect(RecordingCommand(action: .stop, seconds: 5) == nil)
}

@MainActor @Test func openRecordingRepliesOnStartAndOnSave() throws {
    let control = RecordingControl()
    var session = DictationSession()
    let started = Replies(), stopped = Replies(), status = Replies()
    control.handle(try #require(RecordingCommand(action: .start)), session: session, includeSystemAudio: true,
                   toggle: { _ = session.handle(.toggleAudio); _ = session.handle(.ready) }, cancel: {}, reply: started.reply)
    #expect(started.all.isEmpty)
    control.didStart { Issue.record("An open recording has no timer") }
    let id = try #require(started.all.first?.id)
    #expect(started.all.map(\.state) == ["recording"] && started.all.first?.systemAudio == true)

    control.handle(try #require(RecordingCommand(action: .start)), session: session, includeSystemAudio: false,
                   toggle: { Issue.record("A second start must not toggle") }, cancel: {}, reply: status.reply)
    #expect(status.all.last?.state == "failed")

    control.handle(try #require(RecordingCommand(action: .stop, id: id)), session: session, includeSystemAudio: false,
                   toggle: { _ = session.handle(.toggleAudio) }, cancel: {}, reply: stopped.reply)
    control.saved(URL(filePath: "/tmp/a.m4a"), duration: 4.5)
    #expect(stopped.all.count == 1 && stopped.all[0].state == "saved" && stopped.all[0].audioPath == "/tmp/a.m4a")
    #expect(stopped.all[0].durationSeconds == 4.5 && started.all.count == 1 && !control.active)

    control.handle(try #require(RecordingCommand(action: .status, id: id)), session: session, includeSystemAudio: false,
                   toggle: {}, cancel: {}, reply: status.reply)
    #expect(status.all.last?.audioPath == "/tmp/a.m4a")
}

@MainActor @Test func timedRecordingStopsItselfAndRepliesOnlyWhenSaved() async throws {
    let control = RecordingControl()
    let replies = Replies()
    control.handle(try #require(RecordingCommand(action: .start, seconds: 1)), session: DictationSession(),
                   includeSystemAudio: false, toggle: {}, cancel: {}, reply: replies.reply)
    var stops = 0
    control.didStart { stops += 1 }
    #expect(replies.all.isEmpty)
    try await Task.sleep(for: .milliseconds(1300))
    #expect(stops == 1 && replies.all.isEmpty)
    control.saved(URL(filePath: "/tmp/b.m4a"), duration: 1)
    #expect(replies.all.map(\.state) == ["saved"])
}

@MainActor @Test func cancelFailureAndBusyStatesReachTheCommand() throws {
    var busy = DictationSession()
    _ = busy.handle(.toggle)
    let control = RecordingControl()
    let replies = Replies()
    control.handle(try #require(RecordingCommand(action: .start)), session: busy, includeSystemAudio: false,
                   toggle: { Issue.record("Must not interrupt the user") }, cancel: {}, reply: replies.reply)
    control.handle(try #require(RecordingCommand(action: .status)), session: busy, includeSystemAudio: false,
                   toggle: {}, cancel: {}, reply: replies.reply)
    #expect(replies.all.map(\.state) == ["failed", "busy"])

    // A failure before recording starts answers the waiting start.
    replies.all = []
    control.handle(try #require(RecordingCommand(action: .start)), session: DictationSession(), includeSystemAudio: false,
                   toggle: {}, cancel: {}, reply: replies.reply)
    control.failed("Microphone access is off.")
    #expect(replies.all.map(\.error) == ["Microphone access is off."] && !control.active)

    // Cancelling records "cancelled", and the reset that follows changes nothing.
    replies.all = []
    control.handle(try #require(RecordingCommand(action: .start)), session: DictationSession(), includeSystemAudio: false,
                   toggle: {}, cancel: {}, reply: replies.reply)
    control.didStart {}
    let id = try #require(replies.all.first?.id)
    var cancelled = false
    control.handle(try #require(RecordingCommand(action: .cancel)), session: DictationSession(), includeSystemAudio: false,
                   toggle: {}, cancel: { cancelled = true; control.failed("reset") }, reply: replies.reply)
    control.handle(try #require(RecordingCommand(action: .status, id: id)), session: DictationSession(), includeSystemAudio: false,
                   toggle: {}, cancel: {}, reply: replies.reply)
    #expect(cancelled && replies.all.map(\.state) == ["recording", "cancelled", "cancelled"])
}

@MainActor @Test func socketCarriesCommandsToTheAppAndReportsAMissingApp() async throws {
    let path = URL.temporaryDirectory.appending(path: "steno-\(UUID().uuidString.prefix(8)).sock")
    let missing = path.deletingLastPathComponent().appending(path: "steno-missing.sock")
    #expect(throws: RecordingSocket.Failure.notRunning) { try RecordingSocket.send(RecordingCommand(action: .status)!, path: missing) }
    let received = Mutex<[RecordingCommand.Action]>([])
    let server = try RecordingServer(path: path) { command, reply in
        received.withLock { $0.append(command.action) }
        if command.action == .stop {
            // A later reply, as when the file is still saving.
            Task { reply(RecordingReply(state: "saved", audioPath: "/tmp/c.m4a")) }
        } else {
            reply(RecordingReply(state: "idle"))
        }
    }
    defer { server.stop() }
    let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
    #expect((attributes[.posixPermissions] as? Int) == 0o600)
    let status = try await Task.detached { try RecordingSocket.send(RecordingCommand(action: .status)!, path: path) }.value
    let stop = try await Task.detached { try RecordingSocket.send(RecordingCommand(action: .stop)!, path: path) }.value
    #expect(status.state == "idle" && stop.audioPath == "/tmp/c.m4a")
    #expect(received.withLock { $0 } == [.status, .stop])
}
