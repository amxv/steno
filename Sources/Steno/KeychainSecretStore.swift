import Foundation
import StenoCore

enum KeyError: LocalizedError {
    case operationFailed
    case missing
    var errorDescription: String? {
        switch self {
        case .operationFailed: "Could not access the provider key in the login Keychain."
        case .missing: "Enter an API key in Settings."
        }
    }
}

actor KeychainSecretStore: SecretStore {
    static let providerService = "com.amxv.steno.provider-key"
    private let service: String
    private let caches: Bool
    private let keychain = "login.keychain-db"
    private var cache = [String: String]()

    /// `caches: false` reads the Keychain every time, so a value another steno
    /// process saved or removed is seen at once.
    init(service: String = KeychainSecretStore.providerService, caches: Bool = true) {
        self.service = service
        self.caches = caches
    }

    /// A test copy never opens the Keychain. It has the keys it was given while it runs.
    private var testKey: String? {
        guard service == Self.providerService else { return nil }
        return ProcessInfo.processInfo.environment["STENO_PROVIDER_KEY"].flatMap { $0.isEmpty ? nil : $0 }
    }

    func key(for providerID: String) throws -> String? {
        if Places.current.isTestCopy { return cache[providerID] ?? testKey }
        if caches, let value = cache[providerID] { return value }
        let value = try read(providerID)
        if caches { cache[providerID] = value }
        return value
    }

    private func read(_ providerID: String) throws -> String? {
        let (status, bytes) = try run(["find-generic-password", "-s", service, "-a", providerID, "-w", keychain])
        if status == 44 { return nil }
        guard status == 0, var key = String(data: bytes, encoding: .utf8) else { throw KeyError.operationFailed }
        if key.hasSuffix("\n") { key.removeLast() }
        return key
    }

    func setKey(_ key: String?, for providerID: String) throws {
        if Places.current.isTestCopy {
            cache[providerID] = key
            return
        }
        // The write command travels over stdin to security's interactive parser.
        guard !providerID.isEmpty, providerID.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { throw KeyError.operationFailed }
        cache.removeValue(forKey: providerID)
        guard let key, !key.isEmpty else {
            let (status, _) = try run(["delete-generic-password", "-s", service, "-a", providerID, keychain])
            guard status == 0 || status == 44 else { throw KeyError.operationFailed }
            return
        }
        let hex = key.utf8.map { String(format: "%02x", $0) }.joined()
        let command = "add-generic-password -U -s \(service) -a \(providerID) -X \(hex) \(keychain)\n"
        let (status, _) = try run(["-i"], input: Data(command.utf8))
        guard status == 0, try read(providerID) == key else { throw KeyError.operationFailed }
        if caches { cache[providerID] = key }
    }

    private func run(_ args: [String], input: Data? = nil) throws -> (Int32, Data) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/security")
        process.arguments = args
        process.standardError = FileHandle.nullDevice
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        do {
            try process.run()
            if let input { try stdin.fileHandleForWriting.write(contentsOf: input) }
            try stdin.fileHandleForWriting.close()
            let bytes = try stdout.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return (process.terminationStatus, bytes)
        } catch { throw KeyError.operationFailed }
    }
}
