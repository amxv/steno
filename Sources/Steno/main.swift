import AppKit
import Security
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

let args = Array(CommandLine.arguments.dropFirst())
if args == ["--version"] {
    print(stenoVersion)
    exit(0)
}

func runApp(startupCheck: Bool) throws {
    let lock: SingleInstanceLock
    do { lock = try SingleInstanceLock() }
    catch SingleInstanceLock.Failure.alreadyRunning {
        if startupCheck { fail("Another steno instance holds the lock") }
        return
    }
    let model = try AppModel()
    let app = NSApplication.shared
    let delegate = try AppDelegate(startupCheck: startupCheck, model: model)
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime((lock, delegate)) { app.run() }
}

do {
    if args.isEmpty || args == ["--startup-check"] {
        try runApp(startupCheck: !args.isEmpty)
    } else if args == ["--check"] {
        let model = try AppModel()
        print("version: \(stenoVersion)\nsignature: \(signatureKind())")
        let status = PermissionStatus()
        print("Accessibility: \(status.accessibility ? "granted" : "not granted")")
        print("Microphone: \(status.microphoneText)")
        print("AppleFnUsageType: \(status.fnUsage.map(String.init) ?? "system default")")
        let probe = EventTapMonitor(binding: model.settings.hotkey)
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
        let monitor = EventTapMonitor(binding: try SettingsStore().load().hotkey, diagnostics: true)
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
        let style: FormattingStyle
        if args.count == 2 { style = .plain }
        else if args.count == 4, args[2] == "--style", let value = FormattingStyle(rawValue: args[3]) { style = value }
        else { fail("Usage: --transcribe-file <path> [--style plain|terminal|markdown]") }
        let model = try AppModel()
        let reply = try await model.transcribe(file: URL(filePath: args[1]))
        print("Transcript: \(reply.text)\nTranscription time: \(String(format: "%.2f s", reply.seconds))")
        let start = ContinuousClock.now
        let corrected = model.correct(reply.text)
        let duration = start.duration(to: .now)
        print("Dictionary-corrected: \(corrected)\nDictionary time: \(duration)")
        if model.settings.cleanup.enabled && !corrected.isEmpty {
            let target = CleanupTarget(name: "the target app", style: style)
            let clean = try await model.clean(corrected, target: target)
            if let reason = clean.result.skippedReason { print("Cleanup skipped: \(reason)") }
            print("Cleaned: \(clean.result.text)\nCleanup time: \(String(format: "%.2f s", clean.seconds))")
        } else {
            print("Cleaned: \(corrected)\nCleanup time: 0.00 s (skipped)")
        }
    } else {
        fail("Unknown command or invalid argument count")
    }
} catch {
    fail(error.localizedDescription)
}
