import AppKit
import Foundation
import StenoCore

/// Non-interactive commands for agents and scripts. They read and write the same
/// files as the app. Set `STENO_DATA_DIR` to point them at another folder, for
/// example a test fixture, instead of `~/Library/Application Support/steno`.
enum AgentCommands {
    /// The overview `steno help` prints; `AgentHelp` has the per-command help.
    nonisolated static var usage: String { AgentHelp.overview }

    static var dataDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["STENO_DATA_DIR"], !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        return Places.current.support
    }

    static var archive: DeveloperCapture {
        DeveloperCapture(directory: dataDirectory.appending(path: "developer-recordings", directoryHint: .isDirectory))
    }

    static var dictionary: DictionaryStore { DictionaryStore(file: dataDirectory.appending(path: "dictionary.json")) }

    /// Runs `args` when it names an agent command. Returns false for any other command.
    static func run(_ args: [String]) async throws -> Bool {
        guard let group = args.first, ["captures", "cleanup", "clips", "credits", "dictionary", "instructions", "models", "press", "record", "screen-context"].contains(group)
        else { return false }
        if args.contains("--help") || args.contains("-h") {
            print(AgentHelp.text(for: group) ?? AgentHelp.overview)
            return true
        }
        do {
            if group == "clips" {
                try clips(Array(args.dropFirst()))
                return true
            }
            try await runCommand(group, Options(Array(args.dropFirst())))
        }
        catch Failure.usage { throw Failure.usageOf(group) }
        return true
    }

    private static func runCommand(_ group: String, _ options: Options) async throws {
        switch (group, options.positional.first) {
        case ("captures", "list"):
            try options.expect(positional: 1, flags: ["--limit", "--json"])
            let limit = try options.value("--limit").map { value -> Int in
                guard let n = Int(value), n > 0 else { throw Failure.usage }
                return n
            } ?? 20
            try archive.prune()
            let captures = Array(try archive.list().prefix(limit))
            if options.json { try printJSON(captures.map(CaptureJSON.init)) }
            else if captures.isEmpty { print("No developer captures in \(archive.directory.path)") }
            else { captures.forEach { print(summary($0)) } }
        case ("captures", "show"):
            try options.expect(positional: 2, flags: ["--json"])
            try archive.prune()
            let capture = try archive.find(options.positional.dropFirst().first ?? "latest")
            if options.json { try printJSON(CaptureJSON(capture)) } else { print(details(capture)) }
        case ("captures", "rerun"):
            try options.expect(positional: 2, flags: ["--model", "--json"])
            let capture = try archive.find(options.positional.dropFirst().first ?? "latest")
            let record = capture.record
            guard !record.rawTranscript.isEmpty else { throw Failure.noTranscript(record.id) }
            let target = CleanupTarget(name: record.targetApp, style: record.formattingStyle)
            // The stored screen terms go back in; the screenshot was never kept.
            let rerun = try await clean(record.rawTranscript, target: target, choice: try choice(options),
                                        screenTerms: record.screenTerms ?? [])
            if options.json {
                try printJSON(RerunJSON(id: record.id, rawTranscript: record.rawTranscript, previous: .init(record), current: rerun))
            } else {
                print(describe(rerun, raw: record.rawTranscript, stored: record))
            }
        case ("cleanup", nil):
            try options.expect(positional: 0, flags: ["--style", "--app", "--model", "--screen-terms", "--instructions", "--json"])
            let style = try options.value("--style").map { value -> FormattingStyle in
                guard let style = FormattingStyle(rawValue: value) else { throw Failure.usage }
                return style
            } ?? .plain
            guard let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw Failure.emptyInput }
            let terms = try options.value("--screen-terms").map {
                $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } ?? []
            let rerun = try await clean(text, target: CleanupTarget(name: try options.value("--app") ?? "Notes", style: style),
                                        choice: try choice(options), screenTerms: terms, instructions: try options.value("--instructions"))
            if options.json { try printJSON(rerun) } else { print(describe(rerun, raw: text, stored: nil)) }
        case ("models", nil):
            try options.expect(positional: 0, flags: ["--json"])
            let saved = try SettingsStore(file: dataDirectory.appending(path: "settings.json")).load()
            let current = ModelCatalog.cleanupChoice(for: saved.cleanup)?.id
            if options.json {
                try printJSON(ModelsJSON(saved: saved, currentCleanup: current))
            } else {
                print("Transcription models (DeepInfra), saved: \(saved.transcription.model)")
                ModelCatalog.transcription.forEach { print("  \($0.model)  \($0.name)") }
                print("Cleanup models, for --model; saved: \(current ?? "custom \(saved.cleanup.model)")")
                ModelCatalog.cleanup.forEach { print("  \($0.id)  \($0.name) (\($0.provider.name) \($0.model))") }
            }
        case ("dictionary", "list"):
            try options.expect(positional: 1, flags: ["--json"])
            let entries = try dictionary.load()
            if options.json { try printJSON(entries.map(EntryJSON.init)) }
            else if entries.isEmpty { print("The dictionary is empty.") }
            else { entries.forEach { print(line($0)) } }
        case ("dictionary", "add"):
            try options.expect(positional: 2, flags: ["--sounds-like", "--json"])
            guard let term = options.positional.dropFirst().first else { throw Failure.usage }
            var added: DictionaryEntry?
            try dictionary.update { added = try DictionaryEdit.add(term: term, soundsLike: options.values("--sounds-like"), to: &$0) }
            guard let added else { return }
            if options.json { try printJSON(EntryJSON(added)) } else { print("Saved \(line(added))") }
        case ("dictionary", "remove"):
            try options.expect(positional: 2, flags: ["--sounds-like"])
            guard let term = options.positional.dropFirst().first else { throw Failure.usage }
            let aliases = options.values("--sounds-like")
            var removed: DictionaryEntry?
            try dictionary.update { removed = try DictionaryEdit.remove(term: term, soundsLike: aliases, from: &$0) }
            guard let removed else { return }
            print(aliases.isEmpty ? "Removed \(removed.term)" : "Removed \(aliases.joined(separator: ", ")) from \(removed.term)")
        case ("instructions", _):
            try instructions(options)
        case ("screen-context", nil):
            try options.expect(positional: 0, flags: ["--app", "--image", "--json"])
            try await screenContext(options)
        case ("credits", _):
            try await credits(options)
        case ("press", _):
            try press(options)
        case ("record", _):
            try record(options)
        default: throw Failure.usage
        }
    }

    /// Reads or edits the custom cleanup instructions in the saved settings, under the
    /// lock the app shares. A running steno picks up the change before its next dictation.
    private static func instructions(_ options: Options) throws {
        let store = SettingsStore(file: dataDirectory.appending(path: "settings.json"))
        let action = options.positional.first ?? "show"
        var note: String?
        switch action {
        case "show":
            try options.expect(positional: 1, flags: ["--json"])
        case "clear":
            try options.expect(positional: 1, flags: ["--json"])
            try store.update { $0.cleanup.customInstructions = "" }
        case "set", "append", "remove":
            try options.expect(positional: 2, flags: ["--json"])
            let text = options.positional.count > 1 ? options.positional[1]
                : String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            try store.update { settings in
                switch action {
                case "set":
                    let rules = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rules.isEmpty else { throw InstructionsEdit.Failure.empty }
                    settings.cleanup.customInstructions = rules
                case "append":
                    if try !InstructionsEdit.append(text, to: &settings.cleanup.customInstructions) {
                        note = "That instruction is already saved."
                    }
                default:
                    try InstructionsEdit.remove(text, from: &settings.cleanup.customInstructions)
                }
            }
        default: throw Failure.usage
        }
        let saved = try store.read()?.cleanup.customInstructions ?? ""
        let json = InstructionsJSON(instructions: saved, rules: InstructionsEdit.lines(saved), characters: saved.count,
                                    limit: CleanupSettings.customInstructionsLimit)
        if options.json { return try printJSON(json) }
        if let note { print(note + "\n") } else if action != "show" { print("Saved. steno uses these from the next dictation.\n") }
        print(saved.isEmpty ? "No custom instructions." : saved)
        if saved.count > json.limit { print("\nOnly the first \(json.limit.formatted()) characters are sent.") }
    }

    /// What a dictation into the named app, or the frontmost one, would send as screen
    /// context. `--image` writes the screenshot; nothing is uploaded.
    private static func screenContext(_ options: Options) async throws {
        // ScreenCaptureKit needs the window server connection the app sets up at launch.
        _ = NSApplication.shared
        let app: NSRunningApplication?
        if let name = try options.value("--app") {
            app = NSWorkspace.shared.runningApplications.first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }
            guard app != nil else { throw Failure.unknownApp(name) }
        } else {
            app = NSWorkspace.shared.frontmostApplication
        }
        let start = ContinuousClock.now
        let context = await ScreenContextCapture.capture(app)
        let seconds = start.duration(to: .now).secondsValue
        if let path = try options.value("--image"), let image = context?.image {
            try image.write(to: URL(filePath: path))
        }
        let json = ScreenContextJSON(app: app?.localizedName ?? "", seconds: seconds, terms: context?.terms ?? [],
                                     screenshotWidth: context?.image == nil ? nil : context?.imageWidth,
                                     screenshotHeight: context?.image == nil ? nil : context?.imageHeight,
                                     screenshotBytes: context?.image?.count)
        if options.json { try printJSON(json) } else {
            let shot = json.screenshotWidth.map { "\($0)x\(json.screenshotHeight ?? 0) JPEG, \(json.screenshotBytes ?? 0) bytes" }
                ?? "none (needs Screen Recording)"
            print("app: \(json.app)" + String(format: ", read in %.2f s", seconds))
            print("screenshot: \(shot)")
            print("screen terms (\(json.terms.count)): \(json.terms.joined(separator: ", "))")
        }
    }

    private static func choice(_ options: Options) throws -> ModelCatalog.CleanupChoice? {
        guard let id = try options.value("--model") else { return nil }
        guard let choice = ModelCatalog.cleanup(id: id) else { throw Failure.unknownModel(id) }
        return choice
    }

    /// The current dictionary and cleanup prompt on `raw`, as a dictation would run them now,
    /// with the saved cleanup model or `choice`. `STENO_PROVIDER_KEY` replaces the Keychain key.
    /// `screenTerms` stand in for screen context, without a screenshot.
    /// `instructions` replaces the saved custom instructions.
    private static func clean(_ raw: String, target: CleanupTarget, choice: ModelCatalog.CleanupChoice?,
                              screenTerms: [String] = [], instructions: String? = nil) async throws -> RerunJSON.Current {
        let store = SettingsStore(file: dataDirectory.appending(path: "settings.json"))
        let override = ProcessInfo.processInfo.environment["STENO_PROVIDER_KEY"].flatMap { $0.isEmpty ? nil : $0 }
        let model = try override.map { try AppModel(store: store, secrets: FixedSecretStore(key: $0)) } ?? AppModel(store: store)
        let corrected = model.correct(raw)
        let screen = screenTerms.isEmpty ? nil : ScreenContext(terms: screenTerms)
        let reply = try await model.clean(corrected, target: target, choice: choice, screen: screen, instructions: instructions)
        let config = reply.config
        return .init(dictionaryCorrected: corrected, cleaned: reply.result.text, outcome: reply.result.outcome.rawValue,
                     skippedReason: reply.result.skippedReason, rejectedOutput: reply.result.rejectedOutput,
                     cleanupSeconds: reply.seconds, cleanupModel: config.model,
                     cleanupProviderID: config.providerID, vocabulary: model.vocabulary,
                     targetApp: target.name, formattingStyle: target.style)
    }

    private static func describe(_ rerun: RerunJSON.Current, raw: String, stored: DeveloperCapture.Record?) -> String {
        var lines = ["raw: \(raw)", ""]
        if let stored {
            lines += ["stored cleaned (\(stored.cleanupModel), \(stored.cleanupOutcome)): \(stored.cleaned ?? "none")", ""]
        }
        if rerun.dictionaryCorrected != raw { lines += ["dictionary-corrected now: \(rerun.dictionaryCorrected)", ""] }
        lines.append("cleaned now (\(rerun.cleanupModel), \(rerun.outcome)" + String(format: ", %.2f s): ", rerun.cleanupSeconds) + rerun.cleaned)
        if let reason = rerun.skippedReason { lines.append("skipped: \(reason)") }
        if let rejected = rerun.rejectedOutput { lines.append("rejected cleanup reply: \(rejected)") }
        return lines.joined(separator: "\n")
    }

    private static func summary(_ capture: DeveloperCapture.Stored) -> String {
        let r = capture.record
        let text = (r.delivered ?? r.cleaned ?? r.rawTranscript).replacing(/\s+/, with: " ")
        let status = r.transcriptionError != nil ? "transcription=failed" : "cleanup=\(r.cleanupOutcome) delivery=\(r.delivery)"
        return "\(r.id)  \(local(r.createdAt))  \(r.targetApp)  \(String(format: "%.1fs", r.recordingSeconds))  \(status)  \(text.prefix(70))"
    }

    private static func details(_ capture: DeveloperCapture.Stored) -> String {
        let r = capture.record
        var lines = [
            "id: \(r.id)", "created: \(local(r.createdAt))  app version: \(r.appVersion)",
            "target: \(r.targetApp) (\(r.formattingStyle.rawValue))",
            "audio: \(capture.audio.path)", "original audio: \(capture.originalAudio?.path ?? "none")",
            "record: \(capture.recordFile.path)",
            String(format: "recording: %.2f s, trimmed %.2f s, upload %d bytes", r.recordingSeconds, r.silenceTrimmedSeconds, r.uploadBytes),
            "transcription: \(r.transcriptionPrimary.model), answered by \(r.transcriptionAnsweredBy?.model ?? "none")"
                + String(format: " in %.2f s", r.transcriptionSeconds)
                + (r.transcriptionFallbackReason.map { ", fallback: \($0)" } ?? ""),
            "cleanup: \(r.cleanupEnabled ? r.cleanupModel : "disabled"), \(r.cleanupOutcome)" + String(format: " in %.2f s", r.cleanupSeconds)
                + (r.cleanupSkippedReason.map { ", skipped: \($0)" } ?? ""),
            "delivery: \(r.delivery)", "vocabulary: \(r.vocabulary.map { $0.joined(separator: ", ") } ?? "\(r.vocabularyTerms) terms")"
        ]
        if let custom = r.customInstructions { lines.append("custom instructions: \(custom.replacing(/\s+/, with: " "))") }
        if let terms = r.screenTerms {
            let shot = r.screenshotWidth.map { "\($0)x\(r.screenshotHeight ?? 0) JPEG, \(r.screenshotBytes ?? 0) bytes (not kept)" } ?? "none"
            lines += ["screenshot: \(shot)", "screen terms: \(terms.isEmpty ? "none" : terms.joined(separator: ", "))"]
        }
        if let error = r.transcriptionError { lines.append("transcription error: \(error)") }
        if let error = r.cleanupError { lines.append("cleanup error: \(error)") }
        lines += ["", "raw: \(r.rawTranscript)", "", "dictionary-corrected: \(r.dictionaryCorrected)", "",
                  "cleaned: \(r.cleaned ?? "none")", "", "delivered: \(r.delivered ?? "none")"]
        if let rejected = r.cleanupRejectedOutput { lines += ["", "rejected cleanup reply: \(rejected)"] }
        return lines.joined(separator: "\n")
    }

    private static func line(_ entry: DictionaryEntry) -> String {
        entry.term + (entry.soundsLike.isEmpty ? "" : "  (sounds like: \(entry.soundsLike.joined(separator: ", ")))")
    }

    private static func local(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return format.string(from: date)
    }

    static func printJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    enum Failure: LocalizedError {
        case usage, usageOf(String), emptyInput, noTranscript(String), unknownModel(String), unknownApp(String)
        var errorDescription: String? {
            switch self {
            case .usage: AgentCommands.usage
            case .usageOf(let command): "Invalid arguments for `steno \(command)`.\n\n" + (AgentHelp.text(for: command) ?? AgentHelp.overview)
            case .emptyInput: "Expected a transcript on stdin."
            case .noTranscript(let id): "Capture \(id) has no transcript to clean."
            case .unknownModel(let id): "No cleanup model \(id). Run `steno models` for the IDs."
            case .unknownApp(let name): "No running app named \(name)."
            }
        }
    }

    /// Positional arguments, repeatable `--name value` options and the `--json` switch.
    struct Options {
        var positional: [String] = []
        var pairs: [(String, String)] = []
        var json = false

        init(_ args: [String]) throws {
            var rest = args[...]
            while let arg = rest.popFirst() {
                if arg == "--json" { json = true }
                else if arg.hasPrefix("--") {
                    guard let value = rest.popFirst() else { throw Failure.usage }
                    pairs.append((arg, value))
                } else { positional.append(arg) }
            }
        }

        func expect(positional limit: Int, flags: Set<String>) throws {
            guard positional.count <= limit, pairs.allSatisfy({ flags.contains($0.0) }),
                  !json || flags.contains("--json") else { throw Failure.usage }
        }

        func values(_ name: String) -> [String] { pairs.filter { $0.0 == name }.map(\.1) }

        func value(_ name: String) throws -> String? {
            let found = values(name)
            guard found.count <= 1 else { throw Failure.usage }
            return found.first
        }
    }
}
