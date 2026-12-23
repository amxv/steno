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
}
