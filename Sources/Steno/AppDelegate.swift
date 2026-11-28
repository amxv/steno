import AppKit
import AVFoundation
import StenoCore
import SwiftUI

let stenoVersion = "0.1.0"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startupCheck: Bool
    private let model: AppModel
    private let dictation: DictationController
    private var toggleItem: NSMenuItem?
    private var microphoneItem: NSMenuItem?
    private var terminationSignal: DispatchSourceSignal?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    init(startupCheck: Bool, model: AppModel) throws {
        self.startupCheck = startupCheck
        self.model = model
        dictation = try DictationController(model: model)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        dictation.onStateChange = { [weak self] in self?.refreshDictationMenu() }
        dictation.onMissingKey = { [weak self] in self?.openSettings() }
        // Give an installer-requested quit the same cleanup path as the Quit menu item.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminationSignal = source
        if startupCheck {
            print("steno \(stenoVersion) startup OK")
            NSApp.terminate(nil)
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "steno")
        item.button?.toolTip = "steno dictation"
        let menu = NSMenu()
        menu.delegate = self
        toggleItem = menu.addItem(withTitle: "Start Dictation", action: #selector(toggleDictation), keyEquivalent: "")
        toggleItem?.target = self
        microphoneItem = menu.addItem(withTitle: "Open Microphone Settings…", action: #selector(openMicrophoneSettings), keyEquivalent: "")
        microphoneItem?.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "steno \(stenoVersion)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit steno", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item
        refreshDictationMenu()
    }

    func applicationWillTerminate(_ notification: Notification) { dictation.cancel() }

    @objc private func toggleDictation() { dictation.toggle() }

    @objc private func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    private func refreshDictationMenu() {
        let state = dictation.session.state
        let active = state != .idle
        toggleItem?.title = active ? "Stop Dictation" : "Start Dictation"
        toggleItem?.action = [.transcribing, .delivering, .stopping].contains(state) ? nil : #selector(toggleDictation)
        statusItem?.button?.image = NSImage(systemSymbolName: active ? "waveform.circle.fill" : "waveform",
                                           accessibilityDescription: active ? "Dictation active" : "steno")
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        microphoneItem?.isHidden = permission != .denied && permission != .restricted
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

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { refreshDictationMenu() }
}
