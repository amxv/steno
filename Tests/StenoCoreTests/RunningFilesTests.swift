import Foundation
import StenoCore
import Testing

private func bundle(_ url: URL, id: String = "com.example.steno", version: String) throws {
    let contents = url.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": version], format: .xml, options: 0)
        .write(to: contents.appending(path: "Info.plist"))
}

@Test func anUnusedBundleIsExchangedAndLeftToTheInstaller() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = root.appending(path: "steno.app"), staged = root.appending(path: ".steno-release.1/steno.app")
    try bundle(app, version: "1")
    try bundle(staged, version: "2")
    try RunningFiles.exchange(staged, with: app)
    #expect(try String(contentsOf: app.appending(path: "Contents/Info.plist"), encoding: .utf8).contains("<string>2</string>"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == [".steno-release.1", "steno.app"])
    #expect(throws: POSIXError.self) { try RunningFiles.exchange(root.appending(path: "none"), with: app) }
}

@Test func onlyAnInstallerRemovesTheStagesOfOthers() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["steno.app", ".steno-replaced-1.app", ".steno-release.mine", ".steno-release.other", ".other"] {
        try bundle(root.appending(path: name), version: "1")
    }
    func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() }
    RunningFiles.removeUnused(in: [root, root.appending(path: "missing")])
    #expect(try left() == [".other", ".steno-release.mine", ".steno-release.other", "steno.app"])
    RunningFiles.removeUnused(in: [root], stage: root.appending(path: ".steno-release.mine"))
    #expect(try left() == [".other", ".steno-release.mine", "steno.app"])
}

@Test func aProcessIsFoundInTheFolderItRunsFrom() throws {
    let own = try #require(RunningFiles.path())
    #expect(RunningFiles.areUsed(in: URL(filePath: own).deletingLastPathComponent()))
    #expect(!RunningFiles.areUsed(in: URL.temporaryDirectory.appending(path: UUID().uuidString)))
}

@Test func stenoKnowsWhenAnotherTookItsPlace() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = root.appending(path: "steno.app"), binary = app.appending(path: "Contents/MacOS/steno")
    try bundle(app, version: "1")
    try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: binary)
    let steno = OwnBundle(url: app, bundleID: "com.example.steno")
    let own = try #require(realpath(binary.path, nil).map { String(cString: $0) })
    #expect(!steno.isReplaced(running: own))
    // Also when it was opened through the link a move left.
    let link = root.appending(path: "old.app")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
    #expect(!OwnBundle(url: link, bundleID: "com.example.steno").isReplaced(running: own))
    // Kept by an update, or deleted by something else.
    #expect(steno.isReplaced(running: "/kept/steno") && steno.isReplaced(running: nil))
    // Or replaced at the same path.
    try FileManager.default.moveItem(at: binary, to: root.appending(path: "aside"))
    try Data().write(to: binary)
    #expect(steno.isReplaced(running: own))
    // Nothing to restart into: a different app, or none.
    #expect(!OwnBundle(url: app, bundleID: "com.example.other").isReplaced(running: nil))
    try FileManager.default.removeItem(at: app)
    #expect(!steno.isReplaced(running: nil) && !steno.isReplaced(running: "/moved/steno"))
}
