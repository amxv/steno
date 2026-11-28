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
