import AppKit
import AVFoundation
import OSLog
import StenoCore
import SwiftUI

let stenoVersion = "0.6.2"

final class AppDelegate: NSObject, NSApplicationDelegate {
    enum Start { case normal, check, afterUpdate }
    private let start: Start
    /// Taken over from the version before an update. Otherwise `runApp` holds it.
    private var lock: SingleInstanceLock?
    /// Why steno still runs from the place it should have moved from.
    private let moveProblem: String?
    private let model: AppModel
    private let dictation: DictationController
    private let screen: ScreenRecorder
    private let permissions = Permissions()
    private var permissionTimer: Timer?
    private var eventTap: EventTapMonitor?
    private let generalControls: GeneralSettingsControls
    private var toggleItem: NSMenuItem?
    private var audioItem: NSMenuItem?
    private var screenItem: NSMenuItem?
    private var discardItem: NSMenuItem?
    private var videoItem: NSMenuItem?
    private var retryItem: NSMenuItem?
    private var recoverItem: NSMenuItem?
    private var microphoneItem: NSMenuItem?
    private var terminationSignal: DispatchSourceSignal?
    private var settingsWindow: NSWindow?
    private let settingsNavigation = SettingsNavigation()
    private var statusItem: NSStatusItem?
    private var history: HistoryMenu?
    private var supportWatcher: SupportFolderWatcher?
    private var captureRetention: Timer?
    private var recordingServer: RecordingServer?
    private let usage: UsageRecorder
    private let credits: ConsoleCreditsMonitor
    private var creditsMenu: ConsoleCreditsMenu?
    private lazy var updateRestart = UpdateRestart(own: ownBundle, isIdle: { [weak self] in self?.isIdle == true }, onFailure: { [weak self] in
        self?.dictation.warn("steno was updated but could not restart. Quit it and open it again.")
    })
    private var menuIsOpen = false
    private lazy var addWordWindow = AddWordWindow(app: model)

    init(start: Start, model: AppModel, moveProblem: String? = nil) throws {
        self.start = start
        self.moveProblem = moveProblem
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
        screen = ScreenRecorder(model: model)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        dictation.onStateChange = { [weak self] in
            guard let self else { return }
            eventTap?.setDictationActive(dictation.session.state != .idle)
            if dictation.session.state != .idle { screen.clearMessage() }
            refreshDictationMenu()
        }
        screen.onStateChange = { [weak self] in
            guard let self else { return }
            if screen.state != .idle { dictation.clearMessage() }
            refreshDictationMenu()
        }
        // A test copy never comes to the front by itself.
        if !Places.current.isTestCopy { dictation.onMissingKey = { [weak self] in self?.openSettings() } }
        // Give an installer-requested quit the same cleanup path as the Quit menu item.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminationSignal = source
        if start == .afterUpdate { takeOver() }
        refreshPermissions()
        if start == .check {
            print("steno \(stenoVersion) startup OK")
            NSApp.terminate(nil)
            return
        }
        generalControls.restoreLogin()
        HandOver.finish()
        if let moveProblem { DispatchQueue.main.async { HandOver.show(moveProblem) } }
        do {
            recordingServer = try RecordingServer { [weak self] command, reply in
                guard let self else { return reply(.failure("steno is quitting.")) }
                if let key = command.key { return reply(press(key)) }
                if command.action == .takeOver { return reply(handOver()) }
                guard screen.state == .idle || command.action != .start else {
                    return reply(.failure("steno is recording the screen."))
                }
                dictation.handle(command, reply: reply)
            }
        } catch {
            Logger(subsystem: "com.amxv.steno", category: "record").error("steno record is unavailable: \(error.localizedDescription, privacy: .public)")
        }
        supportWatcher = SupportFolderWatcher(model: model)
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
        if Places.current.isTestCopy {
            item.length = NSStatusItem.variableLength
            item.button?.title = "test"
            item.button?.imagePosition = .imageLeading
        }
        let menu = NSMenu()
        menu.delegate = self
        toggleItem = menu.addItem(withTitle: "Start Dictation", action: #selector(toggleDictation), keyEquivalent: "")
        toggleItem?.target = self
        audioItem = menu.addItem(withTitle: "Record Audio", action: #selector(toggleAudio), keyEquivalent: "")
        audioItem?.target = self
        if ScreenRecorder.helper != nil {
            screenItem = menu.addItem(withTitle: "Record Screen", action: #selector(toggleScreen), keyEquivalent: "")
            screenItem?.target = self
            discardItem = menu.addItem(withTitle: "Discard Screen Recording", action: #selector(discardScreen), keyEquivalent: "")
            discardItem?.target = self
            videoItem = menu.addItem(withTitle: "Copy Last Video", action: #selector(copyVideo), keyEquivalent: "")
            videoItem?.target = self
        }
        retryItem = menu.addItem(withTitle: "Retry Last Recording", action: #selector(retryDictation), keyEquivalent: "")
        retryItem?.target = self
        microphoneItem = menu.addItem(withTitle: "Open Microphone Settings…", action: #selector(openMicrophoneSettings), keyEquivalent: "")
        microphoneItem?.target = self
        let creditsMenu = ConsoleCreditsMenu(target: self, action: #selector(openUsage))
        menu.addItem(creditsMenu.item)
        self.creditsMenu = creditsMenu
        menu.addItem(.separator())
        let historyFile = model.store.file.deletingLastPathComponent().appending(path: "history.json")
        let history = HistoryMenu(store: HistoryStore(file: historyFile))
        self.history = history
        dictation.onDelivery = history.append
        recoverItem = menu.addItem(withTitle: "Recover Cancelled Dictation", action: #selector(recoverDictation), keyEquivalent: "")
        recoverItem?.target = self
        menu.addItem(withTitle: "Recent", action: nil, keyEquivalent: "").submenu = history.menu
        menu.addItem(withTitle: "Add Word…", action: #selector(addWord), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "steno \(stenoVersion)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit steno", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q").target = NSApp
        item.menu = menu
        statusItem = item
        refreshDictationMenu()
        credits.onChange = { [weak self] in self?.refreshCreditsMenu() }
        credits.start()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissions()
                self?.updateRestart.check()
            }
        }
        removeReplaced()
        // After an update nobody asked for a window.
        if start != .afterUpdate, !Places.current.isTestCopy, !permissions.status.accessibility || permissions.status.microphone != .authorized || permissions.tapUnavailable {
            openPermissions()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        captureRetention?.invalidate()
        recordingServer?.stop()
        supportWatcher?.stop()
        credits.stop()
        eventTap?.stop()
        dictation.quit()
        screen.quit()
        history?.finishPendingWrites()
    }

    private func refreshPermissions() {
        permissions.refresh()
        if permissions.status.accessibility {
            if eventTap == nil {
                let monitor = EventTapMonitor(settings: model.settings) { [weak self] intent in
                    guard let self, start != .check else { return }
                    switch intent {
                    case .toggle: toggleDictation()
                    case .screen: toggleScreen()
                    case .audio: toggleAudio()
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

    /// Whether a restart would go unnoticed.
    private var isIdle: Bool {
        dictation.isIdle && screen.isIdle && !menuIsOpen
            && !NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }

    /// The new version, with everything loaded. It listens for the shortcut as soon as the open steno has
    /// stopped, so a tap in between is not lost, and acts on it once that one is gone.
    private func takeOver() {
        let answer = UpdateRestart.ask(), began = ContinuousClock.now
        if answer == .inUse { exit(0) }
        if answer == .yes {
            refreshPermissions()
            let listened = began.duration(to: .now).secondsValue
            lock = try? SingleInstanceLock(waiting: 1)
            Logger(subsystem: "com.amxv.steno", category: "update").info("Took over. Heard the shortcut after \(listened, privacy: .public) s, alone after \(began.duration(to: .now).secondsValue, privacy: .public) s")
        }
        guard lock == nil else { return }
        // Every key press on the Mac waits for a listener whose main thread is busy.
        eventTap?.stop()
        eventTap = nil
        do { lock = try SingleInstanceLock(waiting: answer == .yes ? 60 : 1) } catch { fail("Another steno is open.") }
    }

    private func handOver() -> RecordingReply {
        guard updateRestart.mayTakeOver() else { return .failure("steno is in use.") }
        // Nothing may begin between the answer and the end.
        eventTap?.stop()
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return RecordingReply(state: "ok")
    }

    /// The version before an update, which has just quit, and any an installer could not remove.
    private func removeReplaced() {
        let folders = [Bundle.main.bundleURL.deletingLastPathComponent()] + (MoveHome()?.oldFolders ?? [])
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { RunningFiles.removeUnused(in: folders) }
    }

    private func openPermissions() {
        refreshPermissions()
        settingsNavigation.tab = .permissions
        openSettings()
    }

    /// Finishes a screen recording too, as it does an audio message.
    @objc private func toggleDictation() {
        if screen.isFilming { screen.toggle() } else { dictation.toggle() }
    }

    @objc private func toggleAudio() {
        // One recording at a time has the microphone.
        if screen.isFilming { screen.remindHowToStop() } else { dictation.toggle(audioOnly: true) }
    }

    @objc private func toggleScreen() {
        guard screen.state != .idle || dictation.session.state == .idle else { return NSSound.beep() }
        dictation.clearMessage()
        screen.toggle()
    }

    /// Stands in for the shortcuts, Esc and the pill's buttons in a test copy, which has none of its own.
    private func press(_ key: RecordingCommand.Key) -> RecordingReply {
        guard Places.current.isTestCopy else { return .failure("Only a test copy takes key presses.") }
        switch key {
        case .dictation: toggleDictation()
        case .audio: toggleAudio()
        case .screen: toggleScreen()
        case .microphone: screen.switchMicrophone()
        case .download: screen.end(.download)
        case .discard: screen.end(.discard)
        case .cancel: dictation.cancel()
        case .recover: dictation.recover()
        case .retry: dictation.retry()
        case .state: break
        case .quit: DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        return RecordingReply(state: "dictation \(dictation.session.state), screen \(screen.state), microphone \(screen.microphone)")
    }

    @objc private func discardScreen() { screen.end(.discard) }
    @objc private func copyVideo() { screen.copyVideo() }
    @objc private func retryDictation() { dictation.retry() }

    @objc private func recoverDictation() { dictation.recover() }

    @objc private func openMicrophoneSettings() {
        Permissions.open(.microphone)
    }

    private func refreshDictationMenu() {
        let state = dictation.session.state
        let active = state != .idle
        retryItem?.isHidden = active || dictation.session.recordingForRetry == nil
        toggleItem?.title = active ? "Stop Dictation" : "Start Dictation"
        recoverItem?.isHidden = !dictation.canRecover
        let canToggle = [.idle, .preparing, .recording].contains(state)
        toggleItem?.isHidden = active && dictation.session.audioOnly
        toggleItem?.action = canToggle ? #selector(toggleDictation) : nil
        audioItem?.title = active ? "Save Audio and Copy Path" : "Record Audio"
        audioItem?.action = state == .recording || !active ? #selector(toggleAudio) : nil
        let filming = screen.isFilming
        screenItem?.title = filming ? "Stop Screen Recording" : "Record Screen"
        screenItem?.action = screen.state == .saving || active ? nil : #selector(toggleScreen)
        discardItem?.isHidden = !filming
        videoItem?.isHidden = filming || screen.last == nil
        if filming {
            toggleItem?.action = nil
            audioItem?.action = nil
        }
        statusItem?.button?.image = NSImage(systemSymbolName: filming ? "record.circle" : active ? "waveform.circle.fill" : "waveform",
                                           accessibilityDescription: filming ? "Recording the screen" : active ? "Dictation active" : "steno")
        let permission = permissions.status.microphone
        microphoneItem?.isHidden = permission != .denied && permission != .restricted
    }

    private func refreshCreditsMenu() {
        creditsMenu?.update(credits.state)
    }

    @objc private func openUsage() {
        settingsNavigation.tab = .usage
        openSettings()
    }

    @objc private func addWord() {
        addWordWindow.show()
    }

    @objc private func openSettings() {
        generalControls.refreshLogin()
        if settingsWindow == nil {
            let window = SettingsWindow.make(SettingsView(app: model, navigation: settingsNavigation, controls: generalControls,
                                                          permissions: permissions, usage: usage, credits: credits))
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
    }

    /// Fetches the balance in the background each time the menu opens; the open
    /// menu's row updates when the reply arrives.
    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        credits.refresh(.menuOpened)
    }

    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }
}

extension AppDelegate: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) { generalControls.cancel() }
    func windowWillClose(_ notification: Notification) { generalControls.cancel() }
}
