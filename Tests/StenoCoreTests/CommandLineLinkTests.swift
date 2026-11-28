import Foundation
import Testing
import StenoCore

@Test func commandLineLinkWritesOnlyItsOwnScript() throws {
    let folder = URL.temporaryDirectory.appending(path: "steno-command-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "steno")
    let app = "/Applications/steno.app/Contents/MacOS/steno"

    #expect(try CommandLineLink.install(executable: app, in: folder) == .installed)
    #expect(try String(contentsOf: file, encoding: .utf8) == CommandLineLink.script(executable: app))
    #expect(FileManager.default.isExecutableFile(atPath: file.path))
    #expect(try CommandLineLink.install(executable: app, in: folder) == .unchanged)
    // A script steno wrote for another path is updated.
    #expect(try CommandLineLink.install(executable: "/tmp/other/steno", in: folder) == .installed)
    #expect(try String(contentsOf: file, encoding: .utf8).contains("exec '/tmp/other/steno' \"$@\""))

    // Anything else named steno is left alone, a symlink included.
    try Data("#!/bin/sh\necho mine\n".utf8).write(to: file)
    #expect(try CommandLineLink.install(executable: app, in: folder) == .foreign)
    #expect(try String(contentsOf: file, encoding: .utf8) == "#!/bin/sh\necho mine\n")
    try FileManager.default.removeItem(at: file)
    try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: app)
    #expect(try CommandLineLink.install(executable: app, in: folder) == .foreign)
}

@Test func commandLineScriptQuotesItsPathAndPrintsHelpWithoutArguments() {
    let script = CommandLineLink.script(executable: "/Users/o'neil/steno.app/Contents/MacOS/steno")
    #expect(script.hasPrefix("#!/bin/sh\n\(CommandLineLink.marker)\n"))
    #expect(script.contains(#"[ "$#" -gt 0 ] || set -- --help"#))
    #expect(script.contains(#"exec '/Users/o'\''neil/steno.app/Contents/MacOS/steno' "$@""#))
    let bin = URL(filePath: "/Users/me/.local/bin", directoryHint: .isDirectory)
    #expect(CommandLineLink.isOnPath(bin, path: "/usr/bin:/Users/me/.local/bin/:/bin"))
    #expect(!CommandLineLink.isOnPath(bin, path: "/usr/bin:/bin"))
    #expect(CommandLineLink.defaultDirectory(environment: ["STENO_COMMAND_DIR": "/tmp/x", "HOME": "/tmp/h"]).path == "/tmp/x")
    #expect(CommandLineLink.defaultDirectory(environment: ["HOME": "/tmp/h"]).path == "/tmp/h/.local/bin")
}
