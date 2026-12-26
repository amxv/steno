import Foundation
import StenoCore

/// `steno record`: the running app records the microphone (and system audio when that
/// setting is on), saves an M4A in ~/Music/steno and returns its path. The clipboard is left alone.
extension AgentCommands {
    static func record(_ options: Options) throws {
        try options.expect(positional: 2, flags: ["--seconds", "--json"])
        let verb = options.positional.first ?? "start"
        guard let action = RecordingCommand.Action(rawValue: verb), action != .takeOver else { throw Failure.usage }
        let seconds = try options.value("--seconds").map { value -> Int in
            guard let n = Int(value) else { throw Failure.usage }
            return n
        }
        if options.positional.isEmpty, seconds == nil { throw Failure.usage }
        let id = try options.positional.dropFirst().first.map { value -> UUID in
            guard action != .start, let id = UUID(uuidString: value) else { throw Failure.usage }
            return id
        }
        guard let command = RecordingCommand(action: action, id: id, seconds: seconds) else { throw Failure.usage }
        let reply = try RecordingSocket.send(command)
        if options.json {
            try printJSON(reply)
            if reply.state == "failed" { exit(1) }
            return
        }
        if reply.state == "failed" { fail(reply.error ?? "The recording failed.") }
        print(describe(reply, action: action))
    }

    private static func describe(_ reply: RecordingReply, action: RecordingCommand.Action) -> String {
        let id = reply.id?.uuidString ?? ""
        let length = reply.durationSeconds.map { String(format: "%.1f s", $0) } ?? ""
        let source = reply.systemAudio == true ? "microphone and system audio" : "microphone"
        switch reply.state {
        case "saved": return reply.audioPath ?? ""
        case "recording" where action == .start:
            return "Recording \(id) (\(source)). Save it with `steno record stop`, discard it with `steno record cancel`."
        case "cancelled": return "Cancelled \(id). Nothing was saved."
        case "idle": return "idle: no recording in progress"
        case "busy": return "busy: the user is dictating or recording"
        default: return "\(reply.state) \(id), \(length), \(source)"
        }
    }
}
