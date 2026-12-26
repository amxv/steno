import Foundation
import StenoCore
import Testing

private func move(_ bundle: String, id: String = "com.amxv.steno", environment: [String: String] = [:]) -> MoveHome? {
    let bundle = URL(filePath: bundle, directoryHint: .isDirectory)
    return MoveHome(places: Places(bundleID: id, bundle: bundle), bundle: bundle, bundleID: id, environment: environment)
}

@Test func onlyACopyAtAnOldPlaceHandsOver() throws {
    let home = URL.homeDirectory.path
    let installed = try #require(move("\(home)/Applications/steno.app"))
    #expect(installed.isHome && !installed.isAtOldPlace)
    // A build from a checkout with the user's identifier stays out of it.
    let build = try #require(move("/tmp/checkout/.build/steno.app"))
    #expect(!build.isHome && !build.isAtOldPlace)
    #expect(build.app.path == "\(home)/Applications/steno.app")
}

@Test func aTestCopyNeverMovesTheUsersSteno() {
    let id = "com.amxv.steno.test", bundle = "/Applications/steno.app"
    #expect(move(bundle, id: id) == nil)
    #expect(move(bundle, id: id, environment: ["HOME": "/tmp/home"]) == nil)
    #expect(move(bundle, id: id, environment: ["HOME": URL.homeDirectory.path, "STENO_APPLICATIONS_DIR": "/tmp/apps"]) == nil)
}

@Test func whatIsLeftAtAnOldPlaceIsFound() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default, id = "com.amxv.steno.test"
    let old = root.appending(path: "Applications/steno.app"), app = root.appending(path: "home/Applications/steno.app")
    func bundle(_ url: URL, _ id: String) throws {
        try fm.createDirectory(at: url.appending(path: "Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
            .write(to: url.appending(path: "Contents/Info.plist"))
    }
    let environment = ["HOME": root.appending(path: "home").path, "STENO_APPLICATIONS_DIR": root.appending(path: "Applications").path]
    func here(_ url: URL) throws -> MoveHome { try #require(move(url.path, id: id, environment: environment)) }

    try bundle(app, id)
    #expect(try here(app).isHome && !here(app).isUnfinished)
    try bundle(old, "com.example.other")
    #expect(try !here(app).isUnfinished)
    try fm.removeItem(at: old)
    try bundle(old, id)
    #expect(try here(app).isUnfinished && here(old).isAtOldPlace)
    try fm.removeItem(at: old)
    try fm.createSymbolicLink(atPath: old.path, withDestinationPath: app.path)
    // Opened through the link, it is the copy in the new place.
    #expect(try here(app).isUnfinished && here(old).isHome && !here(old).isAtOldPlace)
    try fm.removeItem(at: old)
    try fm.createSymbolicLink(atPath: old.path, withDestinationPath: "/tmp")
    #expect(try !here(app).isUnfinished)

    // With ~/Applications linked to the old folder there is nothing to move.
    try fm.removeItem(at: old)
    try fm.removeItem(at: root.appending(path: "home/Applications"))
    try bundle(old, id)
    try fm.createSymbolicLink(at: root.appending(path: "home/Applications"), withDestinationURL: root.appending(path: "Applications"))
    #expect(try here(old).isHome && !here(old).isAtOldPlace && !here(old).isUnfinished)
}
