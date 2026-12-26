import Foundation
import StenoCore
import Testing

private func temporary() throws -> URL {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Test func aSecondCopyLeavesTheRecordingOfTheFirstAlone() throws {
    let root = try temporary()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try RecordingFolder(in: root)
    let recording = first.url.appending(path: "dictation.m4a")
    try Data("speech".utf8).write(to: recording)

    let second = try RecordingFolder(in: root)
    #expect(try Data(contentsOf: recording) == Data("speech".utf8))
    #expect(second.url != first.url)
    try Data("more".utf8).write(to: second.url.appending(path: "dictation.m4a"))
    withExtendedLifetime((first, second)) {}
}

@Test func whatACrashLeftBehindIsDeletedAndLiveCopiesAreNot() throws {
    let root = try temporary()
    defer { try? FileManager.default.removeItem(at: root) }
    let live = try RecordingFolder(in: root)
    var gone: RecordingFolder? = try RecordingFolder(in: root)
    let left = try #require(gone?.url)
    try Data("speech".utf8).write(to: left.appending(path: "dictation.m4a"))
    // macOS gives the lock back when a process ends, however it ends.
    gone = nil

    let next = try RecordingFolder(in: root)
    #expect(!FileManager.default.fileExists(atPath: left.path))
    #expect(FileManager.default.fileExists(atPath: live.url.path))
    withExtendedLifetime((live, next)) {}
}

@Test func theInstalledAppKeepsEveryPlaceItHad() {
    let bundle = URL.homeDirectory.appending(path: "Applications/steno.app", directoryHint: .isDirectory)
    let places = Places(bundleID: "com.amxv.steno", bundle: bundle)
    #expect(!places.isTestCopy && places.tag == nil)
    let home = URL.homeDirectory.path
    #expect(places.installedApp?.path == "\(home)/Applications/steno.app")
    #expect(places.support.path == "\(home)/Library/Application Support/steno")
    #expect(places.movies.path == "\(home)/Movies/steno")
    #expect(places.music.path == "\(home)/Music/steno")
    #expect(places.downloads.path == "\(home)/Downloads")
    #expect(places.lock.path == "/tmp/steno-\(getuid()).lock")
    #expect(places.socket == URL.temporaryDirectory.appending(path: "steno-control.sock"))
}

@Test(arguments: ["com.amxv.steno.test", "com.example.harness", nil])
func anyOtherBuildSharesNothingWithTheInstalledApp(id: String?) {
    func all(_ places: Places) -> [String] {
        [places.support, places.temporary, places.movies, places.music, places.downloads, places.lock, places.socket].map(\.path)
    }
    let bundle = URL(filePath: "/tmp/checkout/.build/test/steno.app", directoryHint: .isDirectory)
    let users = Places(bundleID: Places.installedID, bundle: bundle), test = Places(bundleID: id, bundle: bundle)
    #expect(test.isTestCopy && test.installedApp == nil)
    #expect(Set(all(test)).isDisjoint(with: all(users)))
    #expect(all(test).dropLast().allSatisfy { $0.hasPrefix("/tmp/checkout/.build/test/steno-test-data/") })

    // Two checkouts don't share either.
    let other = Places(bundleID: id, bundle: URL(filePath: "/tmp/other/.build/test/steno.app", directoryHint: .isDirectory))
    #expect(Set(all(test)).isDisjoint(with: all(other)))
    #expect(test.socket.path.utf8.count < 104)
}

@Test func theseTestsRunAsATestCopy() {
    #expect(Places.current.isTestCopy)
}

@Test func aKeyPressNeedsAKeyAndNothingElseTakesOne() {
    #expect(RecordingCommand(action: .press, key: .dictation) != nil)
    #expect(RecordingCommand(action: .press) == nil)
    #expect(RecordingCommand(action: .start, key: .dictation) == nil)
}
