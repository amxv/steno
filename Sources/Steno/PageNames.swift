import AppKit
import ApplicationServices

/// Asks browsers and other apps built on Chromium for the names of what is on their pages. They keep
/// those to themselves until something asks, because it costs them work, so this asks only during a
/// screen recording. Chromium goes back on its own some time after.
final class PageNames {
    /// The switch that each app was given, to take back at the end.
    private var turnedOn: [pid_t: String] = [:]
    private var observer: (any NSObjectProtocol)?

    /// Names take about half a second to appear, too long to wait for the first click. So this asks
    /// every app with a window on screen now, and others once the user switches to them.
    init() {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        for pid in Set((list ?? []).compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }) {
            ask(NSRunningApplication(processIdentifier: pid))
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.ask(app) }
        }
    }

    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        for (pid, name) in turnedOn { AXUIElementSetAttributeValue(Self.element(pid), name as CFString, kCFBooleanFalse) }
        turnedOn = [:]
    }

    private func ask(_ app: NSRunningApplication?) {
        guard let app, turnedOn[app.processIdentifier] == nil,
              !ScreenContextCapture.excludedApps.contains(app.bundleIdentifier ?? ""),
              let bundle = app.bundleURL, Self.showsPages(bundle) else { return }
        let element = Self.element(app.processIdentifier)
        let quiet = "AXManualAccessibility", screenReader = "AXEnhancedUserInterface"
        if AXUIElementSetAttributeValue(element, quiet as CFString, kCFBooleanTrue) == .success {
            turnedOn[app.processIdentifier] = quiet
            return
        }
        // What a screen reader sets. If one did, it stays on. Chromium does it but answers that it can't.
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, screenReader as CFString, &value)
        guard value as? Bool != true else { return }
        AXUIElementSetAttributeValue(element, screenReader as CFString, kCFBooleanTrue)
        turnedOn[app.processIdentifier] = screenReader
    }

    private nonisolated static func element(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        return app
    }

    /// Chromium draws pages in a helper app with this in its name, beside its framework or inside it.
    /// Other apps are left alone, because some move their windows differently once asked.
    nonisolated static func showsPages(_ app: URL) -> Bool {
        let files = FileManager.default
        let frameworks = app.appending(path: "Contents/Frameworks")
        let found = (try? files.contentsOfDirectory(atPath: frameworks.path)) ?? []
        return found.contains { name in
            if name.hasSuffix("(Renderer).app") { return true }
            guard name.hasSuffix(".framework") else { return false }
            let helpers = frameworks.appending(path: "\(name)/Versions/Current/Helpers")
            return (try? files.contentsOfDirectory(atPath: helpers.path))?.contains { $0.hasSuffix("(Renderer).app") } ?? false
        }
    }
}
