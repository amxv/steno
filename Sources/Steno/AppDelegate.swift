import AppKit

let stenoVersion = "0.1.0"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startupCheck: Bool
    private var statusItem: NSStatusItem?

    init(startupCheck: Bool) {
        self.startupCheck = startupCheck
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if startupCheck {
            print("steno \(stenoVersion) startup OK")
            NSApp.terminate(nil)
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "steno")
        item.button?.toolTip = "steno dictation"
        let menu = NSMenu()
        menu.addItem(withTitle: "steno \(stenoVersion)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit steno", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item
    }
}
