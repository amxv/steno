import AppKit
import AVFoundation
import Combine
import StenoCore
import SwiftUI

let stenoVersion = "0.2.0"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startupCheck: Bool
    private let model: AppModel
    private let dictation: DictationController
    private let permissions = Permissions()
    private var permissionsWindow: NSWindow?
    private var permissionTimer: Timer?
    private var eventTap: EventTapMonitor?
    private let generalControls: GeneralSettingsControls
    private var toggleItem: NSMenuItem?
    private var retryItem: NSMenuItem?
    private var microphoneItem: NSMenuItem?
    private var terminationSignal: DispatchSourceSignal?
    private var settingsWindow: NSWindow?
    private let settingsNavigation = SettingsNavigation()
    private var statusItem: NSStatusItem?
    private var history: HistoryMenu?
    private var dictionaryWatcher: DictionaryWatcher?
    private var captureRetention: Timer?
    private let usage: UsageRecorder
    private let credits: ConsoleCreditsMonitor
    private var creditsMenu: ConsoleCreditsMenu?
    private var settingsChange: AnyCancellable?

    init(startupCheck: Bool, model: AppModel) throws {
        self.startupCheck = startupCheck
        self.model = model
        generalControls = GeneralSettingsControls(app: model)
        usage = UsageRecorder(folder: model.store.file.deletingLastPathComponent())
        credits = ConsoleCreditsMonitor(folder: model.store.file.deletingLastPathComponent(),
                                        selectedID: model.settings.creditsOrganizationID)
        model.usage = usage
        usage.fetchModels = { [weak model] id in
            guard let model else { throw CancellationError() }
            return try await model.models(providerID: id)
        }
        dictation = try DictationController(model: model)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        dictation.onStateChange = { [weak self] in
            guard let self else { return }
            eventTap?.setDictationActive(dictation.session.state != .idle)
            refreshDictationMenu()
        }
        dictation.onMissingKey = { [weak self] in self?.openSettings() }
        // Give an installer-requested quit the same cleanup path as the Quit menu item.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminationSignal = source
        refreshPermissions()
        if startupCheck {
            print("steno \(stenoVersion) startup OK")
            NSApp.terminate(nil)
            return
        }
        dictionaryWatcher = DictionaryWatcher(model: model)
        Task { [usage, model] in await usage.refresh(providers: model.settings.providers) }
        // Developer captures expire after 12 hours, whether or not capture is still on.
        DeveloperCaptureDraft.pruneArchive()
        captureRetention = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { _ in
            DeveloperCaptureDraft.pruneArchive()
        }
        Task { await AudioRecorder.preloadAudioComponent() }
        let providerID = model.settings.transcription.providerID
        Task { _ = try? await model.secrets.key(for: providerID) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "steno")
        item.button?.toolTip = "steno dictation"
        let menu = NSMenu()
        menu.delegate = self
        toggleItem = menu.addItem(withTitle: "Start Dictation", action: #selector(toggleDictation), keyEquivalent: "")
        toggleItem?.target = self
        retryItem = menu.addItem(withTitle: "Retry Last Recording", action: #selector(retryDictation), keyEquivalent: "")
        retryItem?.target = self
        microphoneItem = menu.addItem(withTitle: "Open Microphone Settings…", action: #selector(openMicrophoneSettings), keyEquivalent: "")
        microphoneItem?.target = self
        let creditsMenu = ConsoleCreditsMenu(statusItem: item, target: self, action: #selector(openUsage))
        menu.addItem(creditsMenu.item)
        self.creditsMenu = creditsMenu
        menu.addItem(.separator())
        let historyFile = model.store.file.deletingLastPathComponent().appending(path: "history.json")
        let history = HistoryMenu(store: HistoryStore(file: historyFile))
        self.history = history
        dictation.onDelivery = history.append
        menu.addItem(withTitle: "Recent", action: nil, keyEquivalent: "").submenu = history.menu
        menu.addItem(withTitle: "Add Word…", action: #selector(addWord), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Permissions…", action: #selector(openPermissions), keyEquivalent: "").target = self
        menu.addItem(withTitle: "steno \(stenoVersion)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit steno", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item
        refreshDictationMenu()
        credits.onChange = { [weak self] in self?.refreshCreditsMenu() }
        settingsChange = model.$settings.map(\.showCreditsInMenuBar).removeDuplicates().dropFirst()
            .sink { [weak self] show in self?.refreshCreditsMenu(showInMenuBar: show) }
        credits.start()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
        if !permissions.status.accessibility || permissions.status.microphone != .authorized || permissions.tapUnavailable {
            openPermissions()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        captureRetention?.invalidate()
        dictionaryWatcher?.stop()
        credits.stop()
        eventTap?.stop()
        dictation.quit()
        history?.finishPendingWrites()
    }

    private func refreshPermissions() {
        permissions.refresh()
        if permissions.status.accessibility {
            if eventTap == nil {
                let monitor = EventTapMonitor(binding: model.settings.hotkey) { [weak self] intent in
                    guard let self, !startupCheck else { return }
                    switch intent {
                    case .toggle: dictation.toggle()
                    case .cancel: dictation.cancel()
                    }
                }
                monitor.setDictationActive(dictation.session.state != .idle)
                monitor.start()
                eventTap = monitor
                generalControls.monitor = monitor
            }
        } else {
            generalControls.cancel()
            eventTap?.stop()
            eventTap = nil
        }
        permissions.tapUnavailable = permissions.status.accessibility && eventTap?.isEnabled != true
        if settingsWindow?.isVisible == true { generalControls.refreshLogin() }
    }

    @objc private func openPermissions() {
        refreshPermissions()
        if permissionsWindow == nil {
            let view = PermissionsView(permissions: permissions, app: model)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "steno Permissions"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 460, height: 380))
            window.center()
            permissionsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        permissionsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleDictation() { dictation.toggle() }
    @objc private func retryDictation() { dictation.retry() }

    @objc private func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    private func refreshDictationMenu() {
        let state = dictation.session.state
        let active = state != .idle
        retryItem?.isHidden = active || dictation.session.recordingForRetry == nil
        toggleItem?.title = active ? "Stop Dictation" : "Start Dictation"
        toggleItem?.action = [.transcribing, .cleaning, .delivering, .stopping].contains(state) ? nil : #selector(toggleDictation)
        statusItem?.button?.image = NSImage(systemSymbolName: active ? "waveform.circle.fill" : "waveform",
                                           accessibilityDescription: active ? "Dictation active" : "steno")
        let permission = permissions.status.microphone
        microphoneItem?.isHidden = permission != .denied && permission != .restricted
    }

    /// `showInMenuBar` overrides the saved setting while `$settings` is still publishing it.
    private func refreshCreditsMenu(showInMenuBar: Bool? = nil) {
        creditsMenu?.update(credits.state, showInMenuBar: showInMenuBar ?? model.settings.showCreditsInMenuBar)
    }

    @objc private func openUsage() {
        settingsNavigation.tab = .usage
        openSettings()
    }

    @objc private func addWord() {
        settingsNavigation.addWord()
        openSettings()
    }

    @objc private func openSettings() {
        generalControls.refreshLogin()
        if settingsWindow == nil {
            let window = SettingsWindow.make(SettingsView(app: model, navigation: settingsNavigation, controls: generalControls, usage: usage, credits: credits))
            window.delegate = self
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
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshDictationMenu()
        refreshCreditsMenu()
        credits.refresh(.menuOpened)
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) { generalControls.cancel() }
    func windowWillClose(_ notification: Notification) { generalControls.cancel() }
}
