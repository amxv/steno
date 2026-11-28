import AppKit
import SwiftUI
import StenoCore

/// The menu's Add Word… window: the dictionary editor on its own, so it opens
/// at once without building Settings.
final class AddWordWindow: NSObject, NSWindowDelegate {
    private let app: AppModel
    private var window: NSWindow?

    init(app: AppModel) {
        self.app = app
    }

    /// Brings an open window forward, keeping its draft; otherwise starts a new word.
    func show() {
        if window == nil {
            let editor = DictionaryEditor(app: app, entry: DictionaryEntry()) { [weak self] in self?.window?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: editor))
            window.title = "Add Word"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
