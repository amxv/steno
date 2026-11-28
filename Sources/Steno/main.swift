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
        for provider in model.settings.providers {
            let stored = try await model.secrets.key(for: provider.id) != nil
            print("\(provider.name) key: \(stored ? "stored" : "missing")")
        }
    } else if args.count == 2, args[0] == "--set-provider-key" {
        let model = try AppModel()
        let provider = try model.settings.provider(id: args[1])
        guard let key = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { fail("Expected a key on stdin") }
        try await model.secrets.setKey(key, for: provider.id)
        print("Key stored")
    } else if args.count == 2, args[0] == "--transcribe-file" {
        let reply = try await AppModel().transcribe(file: URL(filePath: args[1]))
        print("Transcript: \(reply.text)\nTranscription time: \(String(format: "%.2f s", reply.seconds))")
    } else {
        fail("Unknown command or invalid argument count")
    }
} catch {
    fail(error.localizedDescription)
}
