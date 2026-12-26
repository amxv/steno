import Foundation
import Testing
import StenoCore

@Test func competingLaunchCannotAcquireLockUntilOwnerExits() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    _ = try withExtendedLifetime(SingleInstanceLock(at: url)) {
        #expect(throws: SingleInstanceLock.Failure.alreadyRunning) {
            try SingleInstanceLock(at: url)
        }
    }
    _ = try SingleInstanceLock(at: url)
}

@Test func theNextStenoWaitsForTheLockOfOneThatQuits() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var first: SingleInstanceLock? = try SingleInstanceLock(at: url)
    #expect(throws: SingleInstanceLock.Failure.alreadyRunning) { try SingleInstanceLock(at: url, waiting: 0.05) }
    let next = Task.detached { _ = try SingleInstanceLock(at: url, waiting: 10) }
    try await Task.sleep(for: .milliseconds(100))
    withExtendedLifetime(first) {}
    first = nil
    try await next.value
}
