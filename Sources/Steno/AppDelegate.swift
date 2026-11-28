import AppKit
import SwiftUI

let stenoVersion = "0.1.0"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startupCheck: Bool
    private let model: AppModel
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    init(startupCheck: Bool, model: AppModel) {
        self.startupCheck = startupCheck
        self.model = model
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        if startupCheck {
            print("steno \(stenoVersion) startup OK")
            NSApp.terminate(nil)
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "steno")
        item.button?.toolTip = "steno dictation"
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "steno \(stenoVersion)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit steno", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(app: model)))
            window.title = "steno Settings"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 540, height: 330))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "Quit steno", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        appItem.submenu = application
        let edit = NSMenu(title: "Edit")
        for (name, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                                    ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        editItem.submenu = edit
        NSApp.mainMenu = mainMenu
    }
}
