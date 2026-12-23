import Foundation
import StenoCore

/// `steno clips`: looks into screen recordings. kine does the work, steno finds the clip.
extension AgentCommands {
    static func clips(_ args: [String]) throws {
        guard let verb = args.first, verb != "list" else {
            guard args.count <= 1 else { throw Failure.usage }
            let all = Clip.all()
            if all.isEmpty { print("No screen recordings in \(Clip.library.path)") }
            for clip in all {
                let length = (try? clip.timeline()).map { Clip.clock($0.seconds) } ?? "?"
                print("\(clip.folder.lastPathComponent)  \(length)  \(clip.folder.path)")
            }
            return
        }
        if verb == "text" { return try text(Array(args.dropFirst())) }
        guard ["show", "sheet", "frame", "assert"].contains(verb) else { throw Failure.usage }
        guard let helper = ScreenRecorder.helper else { fail("This build of steno has no screen recorder.") }
        // Everything but the clip's name is for kine. Without a name it is the latest clip.
        var rest = Array(args.dropFirst())
        var name = "latest"
        if let first = rest.first, !first.hasPrefix("--"), Clip.find(first) != nil || verb == "show" || verb == "assert" {
            name = first
            rest.removeFirst()
        }
        guard let clip = Clip.find(name) else { fail("No clip \(name). See `steno clips list`.") }
        var arguments = ([helper.path, verb, clip.folder.path] + rest).map { strdup($0) } + [nil]
        execv(helper.path, &arguments)
        fail("Could not start \(helper.path): \(String(cString: strerror(errno)))")
    }

    private struct ClipText: Encodable {
        let path: String
        let startedAt, seconds: Double
        let speechState: Clip.Notes.SpeechState
        let speechError: String?
        let speech: [Clip.Notes.Phrase]
        let clicks: [Clip.Notes.Click]
        let flickers: [Clip.Timeline.Flicker]
    }

    /// What steno puts on the clipboard, once the words are there.
    private static func text(_ args: [String]) throws {
        let json = args.contains("--json"), names = args.filter { $0 != "--json" }
        guard names.count <= 1, names.first?.hasPrefix("-") != true else { throw Failure.usage }
        let name = names.first ?? "latest"
        guard let clip = Clip.find(name) else { fail("No clip \(name). See `steno clips list`.") }
        let timeline = try clip.timeline()
        var notes = (try? clip.notes()) ?? Clip.Notes()
        // The app is still at work. It writes the notes again when it is done.
        for _ in 0..<240 where notes.speechState == .pending {
            Thread.sleep(forTimeInterval: 0.25)
            notes = (try? clip.notes()) ?? notes
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(ClipText(
                path: clip.folder.path, startedAt: timeline.started_at, seconds: timeline.seconds, speechState: notes.speechState,
                speechError: notes.speechError, speech: notes.speech, clicks: notes.clicks, flickers: timeline.flickers)), as: UTF8.self))
        } else {
            print(clip.text(timeline, notes: notes))
        }
        if notes.speechState == .pending { fail("The words are still not there. Try again later.") }
    }
}
