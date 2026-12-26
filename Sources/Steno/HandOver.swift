import AppKit
import OSLog
import StenoCore

/// Asks for the move to `~/Applications` when the app opens, see `MoveHome`.
enum HandOver {
    private nonisolated static let log = Logger(subsystem: "com.amxv.steno", category: "move")

    /// For a copy opened at an old place, before it starts to work: moves it and opens it at its new place.
    /// Returns true when that one took over. Otherwise steno runs from here, with the problem to show.
    static func run(releasing lock: inout SingleInstanceLock?) throws -> (done: Bool, problem: String?) {
        guard let move = MoveHome(), move.isAtOldPlace else { return (false, nil) }
        let result = move.run()
        log.info("Move to ~/Applications: moved=\(result.moved, privacy: .public) \(result.problem ?? "", privacy: .public)")
        guard result.moved else { return (false, result.problem) }
        lock = nil
        if open(move.app) {
            if let problem = result.problem { show(problem) }
            return (true, nil)
        }
        log.error("The moved steno did not open")
        lock = try SingleInstanceLock()
        return (false, result.problem)
    }

    /// For a copy in its new place, while it works: takes away what is left at the old one.
    static func finish() {
        guard let move = MoveHome(), move.isHome, move.isUnfinished else { return }
        DispatchQueue.global(qos: .utility).async {
            let result = move.run()
            log.info("Finished the move to ~/Applications: \(result.problem ?? "no problem", privacy: .public)")
        }
    }

    /// A test copy never comes to the front.
    static func show(_ problem: String) {
        guard !Places.current.isTestCopy else {
            FileHandle.standardError.write(Data((problem + "\n").utf8))
            return
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "steno now belongs in your own Applications folder"
        alert.informativeText = problem
        alert.runModal()
    }

    /// `-n`, because LaunchServices would bring this process to the front instead.
    nonisolated static func open(_ app: URL, arguments: [String] = []) -> Bool {
        for attempt in 1...3 {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = ["open", "-n", "-g", app.path] + (arguments.isEmpty ? [] : ["--args"] + arguments)
            if (try? process.run()) != nil {
                process.waitUntilExit()
                if process.terminationStatus == 0 { return true }
            }
            if attempt < 3 { Thread.sleep(forTimeInterval: 1) }
        }
        return false
    }
}
