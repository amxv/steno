import StenoCore

/// `press` works a test copy, which has no shortcuts of its own. `just test-app` builds one.
extension AgentCommands {
    static func press(_ options: Options) throws {
        try options.expect(positional: 1, flags: ["--json"])
        guard Places.current.isTestCopy else {
            fail("Only a test copy takes key presses. Build one with `just test-app`, and run this with its own binary.")
        }
        guard let key = options.positional.first.flatMap(RecordingCommand.Key.init),
              let command = RecordingCommand(action: .press, key: key) else { throw Failure.usage }
        let reply = try RecordingSocket.send(command)
        if options.json { return try printJSON(reply) }
        if reply.state == "failed" { fail(reply.error ?? "The key press failed.") }
        print(reply.state)
    }
}
