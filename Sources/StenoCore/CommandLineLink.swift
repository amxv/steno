import Foundation

/// The `steno` command for terminals and agents: a small script in `~/.local/bin`
/// that runs the installed app's binary, so `steno captures list` works from any
/// shell with that folder on its PATH. Installers write it with `steno --install-command`.
public enum CommandLineLink {
    /// Marks a script steno wrote. Any other file at the path is left alone.
    public static let marker = "# steno command line, written by the steno installer"

    public enum Outcome: Equatable, Sendable {
        case installed, unchanged
        /// Something else already uses the name.
        case foreign
    }

    /// `~/.local/bin` under `HOME`, or `STENO_COMMAND_DIR` when set. Installer tests
    /// point `HOME` at a temporary folder, so the real one is never touched.
    public static func defaultDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["STENO_COMMAND_DIR"], !path.isEmpty { return URL(filePath: path, directoryHint: .isDirectory) }
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory) } ?? .homeDirectory
        return home.appending(path: ".local/bin", directoryHint: .isDirectory)
    }

    /// With no arguments the script prints the commands rather than starting a second
    /// copy of the menu bar app in the terminal.
    public static func script(executable: String) -> String {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        return """
        #!/bin/sh
        \(marker)
        [ "$#" -gt 0 ] || set -- --help
        exec \(quoted) "$@"

        """
    }

    /// Writes `<directory>/steno` to run `executable`, replacing only a script steno wrote.
    public static func install(executable: String, in directory: URL) throws -> Outcome {
        let file = directory.appending(path: "steno")
        let wanted = script(executable: executable)
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: file.path)) != nil { return .foreign }
        if fm.fileExists(atPath: file.path) {
            guard let current = try? String(contentsOf: file, encoding: .utf8), current.contains(marker) else { return .foreign }
            if current == wanted { return .unchanged }
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(wanted.utf8).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return .installed
    }

    /// True when `directory` is one of the folders in `path`, a PATH value.
    public static func isOnPath(_ directory: URL, path: String?) -> Bool {
        let target = directory.standardizedFileURL.path
        return (path ?? "").split(separator: ":").contains { URL(filePath: String($0)).standardizedFileURL.path == target }
    }
}
