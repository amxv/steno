import AppKit
import Security
import ServiceManagement
import StenoCore

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func signatureKind() -> String {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation),
                                        &info) == errSecSuccess,
          let attributes = info as? [String: Any] else {
        fail("Unable to inspect steno's code signature")
    }
    if let certs = attributes[kSecCodeInfoCertificates as String] as? [SecCertificate],
       !certs.isEmpty { return "certificate-backed" }
    if let flags = attributes[kSecCodeInfoFlags as String] as? UInt32,
       SecCodeSignatureFlags(rawValue: flags).contains(.adhoc) { return "ad-hoc" }
    fail("No signature found")
}

let ownBundle = OwnBundle()
let args = Array(CommandLine.arguments.dropFirst())
if args == ["--version"] {
    print(stenoVersion)
    exit(0)
}

// Installers put a release in place with this.
if args.count == 3, args[0] == "--exchange-update" {
    do { try RunningFiles.exchange(URL(filePath: args[1]), with: URL(filePath: args[2])) }
    catch { fail("Could not exchange the staged and installed bundles: \(error.localizedDescription)") }
    exit(0)
}

// Installers clean up with this: their own stage, then the folders to look in.
if args.count >= 3, args[0] == "--remove-unused" {
    RunningFiles.removeUnused(in: args.dropFirst(2).map { URL(filePath: $0) }, stage: URL(filePath: args[1]))
    exit(0)
}

// Installers run this to add the `steno` command for terminals and agents.
if args == ["--install-command"] {
    guard !Places.current.isTestCopy else { fail("The steno command runs the installed app, not a test copy.") }
    guard let executable = Bundle.main.executablePath else { fail("Cannot find steno's own binary") }
    let directory = CommandLineLink.defaultDirectory()
    let home = ProcessInfo.processInfo.environment["HOME"] ?? URL.homeDirectory.path
    let shown = directory.path.replacingOccurrences(of: home, with: "~")
    do {
        switch try CommandLineLink.install(executable: executable, in: directory) {
        case .installed: print("Installed the steno command at \(shown)/steno")
        case .unchanged: print("The steno command at \(shown)/steno is up to date")
        case .foreign: print("\(shown)/steno is not steno's, so it was left alone. Run \(executable) instead.")
        }
    } catch { fail("Could not install the steno command: \(error.localizedDescription)") }
    if !CommandLineLink.isOnPath(directory, path: ProcessInfo.processInfo.environment["PATH"]) {
        let entry = directory.path.replacingOccurrences(of: home, with: "$HOME")
        print("Add \(shown) to your PATH to run it, for example: echo 'export PATH=\"\(entry):$PATH\"' >> ~/.zprofile")
    }
    exit(0)
}

func runApp(startupCheck: Bool) throws {
    try Places.current.prepare()
    var lock: SingleInstanceLock?
    do { lock = try SingleInstanceLock() }
    catch SingleInstanceLock.Failure.alreadyRunning {
        if startupCheck { fail("Another steno instance holds the lock") }
        return
    }
    let move = startupCheck ? (done: false, problem: nil) : try HandOver.run(releasing: &lock)
    if move.done { return }
    if !Places.current.isTestCopy { RecordingFolder.removeSharedFolder() }
    let delegate = try AppDelegate(start: startupCheck ? .check : .normal, model: AppModel(), moveProblem: move.problem)
    withExtendedLifetime(lock) { run(delegate) }
}

func run(_ delegate: AppDelegate) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}

do {
    if args.isEmpty || args == ["--startup-check"] {
        try runApp(startupCheck: !args.isEmpty)
    } else if args == ["--take-over"] {
        // The delegate takes the lock over once everything is loaded.
        run(try AppDelegate(start: .afterUpdate, model: AppModel()))
    } else if args == ["--check"] {
        let model = try AppModel()
        print("version: \(stenoVersion)\nsignature: \(signatureKind())")
        let status = PermissionStatus()
        print("Accessibility: \(status.accessibility ? "granted" : "not granted")")
        print("Microphone: \(status.microphoneText)")
        print("Screen Recording: \(status.screenRecording ? "granted" : "not granted")")
        switch SMAppService.mainApp.status {
        case .enabled: print("Launch at login: enabled")
        case .notRegistered: print("Launch at login: not registered")
        case .requiresApproval: print("Launch at login: requires approval")
        case .notFound: print("Launch at login: service not found")
        @unknown default: print("Launch at login: unknown")
        }
        print("AppleFnUsageType: \(status.fnUsage.map(String.init) ?? "system default")")
        // It must not take a shortcut from the running app.
        let probe = EventTapMonitor(settings: model.settings, diagnostics: true, quiet: true)
        probe.start()
        print("Event tap created and enabled: \(probe.isEnabled ? "yes" : "no")")
        probe.stop()
        for provider in model.settings.providers {
            let stored = try await model.secrets.key(for: provider.id) != nil
            print("\(provider.name) key: \(stored ? "stored" : "missing")")
        }
    } else if args.first == "--probe-focus" {
        if args.count == 3, args[1] == "--delay", let delay = Int(args[2]), delay >= 0 {
            try await Task.sleep(for: .seconds(delay))
        } else if args.count != 1 {
            fail("Usage: --probe-focus [--delay <nonnegative seconds>]")
        }
        print(await FocusInspector.inspect().description)
    } else if args.first == "--hotkey-monitor" {
        let seconds: Int
        if args.count == 1 { seconds = 10 }
        else if args.count == 3, args[1] == "--seconds", let value = Int(args[2]), value > 0 { seconds = value }
        else { fail("Usage: --hotkey-monitor [--seconds <positive integer>]") }
        let monitor = EventTapMonitor(settings: try SettingsStore().load(), diagnostics: true)
        monitor.start()
        guard monitor.isEnabled else { monitor.stop(); fail("Hotkey unavailable. Check Accessibility in Permissions.") }
        print("Monitoring hotkey for \(seconds) seconds")
        try await Task.sleep(for: .seconds(seconds))
        monitor.stop()
    } else if args.count == 2, args[0] == "--set-provider-key" {
        let model = try AppModel()
        let provider = try model.settings.provider(id: args[1])
        guard let key = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { fail("Expected a key on stdin") }
        try await model.secrets.setKey(key, for: provider.id)
        print("Key stored")
    } else if args.first == "--transcribe-file" {
        let usage = "Usage: --transcribe-file <path> [--style plain|terminal|markdown] [--probe-lead <seconds>]"
        guard args.count >= 2, args.count.isMultiple(of: 2) else { fail(usage) }
        var style = FormattingStyle.plain
        var lead: Double?
        for index in stride(from: 2, to: args.count, by: 2) {
            let value = args[index + 1]
            switch args[index] {
            case "--style":
                guard let parsed = FormattingStyle(rawValue: value) else { fail(usage) }
                style = parsed
            case "--probe-lead":
                guard let parsed = Double(value), (0...600).contains(parsed) else { fail(usage) }
                lead = parsed
            default: fail(usage)
            }
        }
        let model = try AppModel()
        let pipeline = model.transcriptionPipeline
        let probe = RecordingProbe()
        defer { probe.cancel() }
        if let lead {
            probe.begin(pipeline) { print("Probe: transcription key rejected") }
            try await Task.sleep(for: .seconds(lead))
        }
        let outcome = lead == nil ? ProbeOutcome.answered : probe.outcome
        if lead != nil {
            switch outcome {
            case .answered: print("Probe: answered")
            case .pending: print("Probe: pending")
            case .failed(let error): print("Probe failed: \(error.localizedDescription)")
            }
        }
        let timed = try await pipeline.transcribe(file: URL(filePath: args[1]), probe: outcome)
        let reply = timed.reply
        if let reason = reply.fallbackStart { print("Fallback started: \(reason)") }
        print("Answered by: \(reply.model.providerID) / \(reply.model.model)")
        print("Transcript: \(reply.text)\nTranscription time: \(String(format: "%.2f s", timed.seconds))")
        let start = ContinuousClock.now
        let corrected = model.correct(reply.text)
        let duration = start.duration(to: .now)
        print("Dictionary-corrected: \(corrected)\nDictionary time: \(duration)")
        if model.settings.cleanup.enabled && !corrected.isEmpty {
            let target = CleanupTarget(name: "the target app", style: style)
            let clean = try await model.clean(corrected, target: target)
            print("Cleanup model: \(clean.config.providerID) / \(clean.config.model)")
            if let reason = clean.result.skippedReason { print("Cleanup skipped: \(reason)") }
            print("Cleaned: \(clean.result.text)\nCleanup time: \(String(format: "%.2f s", clean.seconds))")
        } else {
            print("Cleaned: \(corrected)\nCleanup time: 0.00 s (skipped)")
        }
    } else if args == ["--help"] || args == ["-h"] || args == ["help"] {
        print(AgentHelp.overview)
    } else if args.count == 2, args[0] == "help" {
        guard let text = AgentHelp.text(for: args[1]) else { fail("No help for \(args[1]).\n\n\(AgentHelp.overview)") }
        print(text)
    } else if try await !AgentCommands.run(args) {
        fail("Unknown command or invalid argument count\n\(AgentCommands.usage)")
    }
} catch {
    fail(error.localizedDescription)
}
