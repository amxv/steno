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
let startupCheck = args == ["--startup-check"]
switch args {
case ["--version"]:
    print(stenoVersion)
    exit(0)
case ["--check"]:
    print("version: \(stenoVersion)\nsignature: \(signatureKind())")
    exit(0)
case [], ["--startup-check"]:
    break
default:
    fail("Unknown arguments: \(args.joined(separator: " "))")
}

do {
    let lock = try SingleInstanceLock()
    let app = NSApplication.shared
    let delegate = AppDelegate(startupCheck: startupCheck)
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime((lock, delegate)) { app.run() }
} catch SingleInstanceLock.Failure.alreadyRunning {
    if startupCheck { fail("Another steno instance holds the lock") }
} catch {
    fail("Cannot acquire steno instance lock: \(error)")
}
