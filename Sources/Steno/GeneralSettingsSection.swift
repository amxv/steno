import AppKit
import Carbon.HIToolbox
import ServiceManagement
import StenoCore
import SwiftUI

final class GeneralSettingsControls: ObservableObject {
    weak var monitor: EventTapMonitor?
    @Published private(set) var capturing: Shortcut?
    enum Shortcut {
        case dictation, audio, screen
        var binding: WritableKeyPath<AppSettings, HotkeyBinding> {
            switch self { case .dictation: \.hotkey; case .audio: \.audioHotkey; case .screen: \.screenHotkey }
        }
    }
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var message = "" { didSet { page = nil } }
    /// What fixes the problem in `message`, if a permission does.
    @Published private(set) var page: SystemPage?
    private var captureID = UUID()
    private let app: AppModel

    init(app: AppModel) { self.app = app }

    func begin(_ shortcut: Shortcut) {
        guard let monitor, monitor.isEnabled else {
            message = "Recording a shortcut needs Accessibility.\n\(SystemPage.accessibility.instruction) If it is on already, reopen steno."
            page = .accessibility
            return
        }
        message = ""
        capturing = shortcut
        let id = UUID()
        captureID = id
        monitor.beginCapture { [weak self] result in
            guard let self, id == captureID else { return }
            capturing = nil
            switch result {
            case .selected(let binding):
                do {
                    let others = [Shortcut.dictation, .audio, .screen].filter { $0 != shortcut }
                    guard !others.contains(where: { self.app.settings[keyPath: $0.binding] == binding }) else {
                        message = "Choose a different shortcut for each action."
                        return
                    }
                    try app.save { $0[keyPath: shortcut.binding] = binding }
                    self.monitor?.setShortcuts(RecordingShortcuts(settings: app.settings))
                } catch { message = error.localizedDescription }
            case .invalid: message = "Use fn, fn with modifiers, a right modifier, a modified key, or F13 through F20."
            case .cancelled: break
            }
        }
    }

    func cancel() {
        guard capturing != nil else { return }
        captureID = UUID()
        capturing = nil
        monitor?.cancelCapture()
    }

    func setRecordingOption(_ key: WritableKeyPath<AppSettings, Bool>, _ enabled: Bool) {
        do {
            try app.save { $0[keyPath: key] = enabled }
            message = ""
        } catch { message = error.localizedDescription }
    }

    func refreshLogin() {
        let status = SMAppService.mainApp.status
        if status != loginStatus { loginStatus = status }
    }

    /// Where steno was when it last registered its login item.
    private static let loginPlace = "LoginItemPlace"

    /// A login item can drop or point nowhere after the bundle moved. If the user turned launch at login on,
    /// register it once from each place steno is installed. After that, one removed in System Settings stays
    /// removed. A build that runs from its checkout must not take the installed app's place.
    func restoreLogin() {
        let place = Bundle.main.bundlePath, service = SMAppService.mainApp
        guard place == Places.current.installedApp?.path, app.settings.launchAtLogin, service.status != .requiresApproval,
              UserDefaults.standard.string(forKey: Self.loginPlace) != place else { return }
        do { try service.register() } catch {
            // Registering what is registered is an error too.
            guard service.status == .enabled else { return message = error.localizedDescription }
        }
        UserDefaults.standard.set(place, forKey: Self.loginPlace)
        refreshLogin()
    }

    func setLogin(_ enabled: Bool) {
        guard !Places.current.isTestCopy else {
            message = "A test copy doesn't launch at login."
            return
        }
        let service = SMAppService.mainApp
        defer { refreshLogin() }
        do {
            if enabled, service.status != .enabled, service.status != .requiresApproval {
                try service.register()
                UserDefaults.standard.set(Bundle.main.bundlePath, forKey: Self.loginPlace)
            } else if !enabled, service.status != .notRegistered {
                try service.unregister()
            }
            try app.save { $0.launchAtLogin = enabled }
            message = ""
        } catch { message = error.localizedDescription }
    }
}

struct GeneralSettingsSection: View {
    @ObservedObject var app: AppModel
    @ObservedObject var controls: GeneralSettingsControls

    private func shortcut(_ action: GeneralSettingsControls.Shortcut, _ title: String,
                          _ detail: String, _ binding: HotkeyBinding) -> some View {
        let capturing = controls.capturing == action
        return LabeledContent {
            HStack(spacing: 10) {
                if capturing { Text("Press a shortcut…").foregroundStyle(.secondary) }
                else { KeyCap(text: HotkeyLabel.describe(binding)) }
                Button(capturing ? "Cancel" : "Record…") {
                    if capturing { controls.cancel() } else { controls.begin(action) }
                }
                .disabled(!capturing && controls.capturing != nil)
            }
        } label: {
            Text(title)
            Text(capturing ? "Press a shortcut, or press Escape to cancel." : detail)
        }
    }

    var body: some View {
        Section {
            shortcut(.dictation, "Dictation shortcut", "Tap to start recording, then tap again to paste.", app.settings.hotkey)
            shortcut(.audio, "Audio shortcut", "Tap to record without transcribing, then tap it or the dictation shortcut to save in ~/Music/steno and copy the path. The newest \(AudioExport.kept) are kept.", app.settings.audioHotkey)
            Toggle(isOn: Binding(get: { app.settings.includeSystemAudio }, set: { controls.setRecordingOption(\.includeSystemAudio, $0) })) {
                Text("Include system audio")
                Text("Record your mic and sound from all apps. Playback stays on. Dictation sends both to your transcription provider. Audio messages stay local.")
            }
            if ScreenRecorder.helper != nil {
                shortcut(.screen, "Screen shortcut", "Tap to record the display with the pointer, your mic and system audio, then tap it or the dictation shortcut to paste the path and what you said into a coding agent's chat. The newest \(Clip.kept) are kept in ~/Movies/steno.", app.settings.screenHotkey)
            }
            if !controls.message.isEmpty { SettingsMessage(controls.message, page: controls.page) }
        } header: {
            Text("Dictation")
        } footer: {
            Text("With Secure Keyboard Entry on, modifier taps still work. Key combinations need it off.")
                .settingsFooter()
        }
        Section {
            Toggle(isOn: Binding(get: { controls.loginStatus == .enabled }, set: { controls.setLogin($0) })) {
                Text("Launch at login")
                Text("Keep steno in the menu bar after you log in.")
            }
            if controls.loginStatus == .requiresApproval {
                LabeledContent {
                    HStack {
                        Button("Cancel Request") { controls.setLogin(false) }
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                } label: {
                    Text("Approval needed")
                    Text("Allow steno in Login Items to finish enabling launch at login.")
                }
            }
        } header: {
            Text("Startup")
        }
    }
}

/// The current shortcut, drawn like a key on the keyboard.
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.body, design: .rounded).weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.separator))
    }
}

/// An inline error or status message inside a settings section.
struct SettingsMessage: View {
    let text: String
    let page: SystemPage?
    init(_ text: String, page: SystemPage? = nil) {
        self.text = text
        self.page = page
    }

    var body: some View {
        if let page {
            LabeledContent { Button("Open Settings") { Permissions.open(page) } } label: { label }
        } else {
            label
        }
    }

    private var label: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }
}

extension Text {
    func settingsFooter() -> some View {
        font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum HotkeyLabel {
    static func describe(_ binding: HotkeyBinding) -> String {
        switch binding {
        case .modifierTap(let key): return name(key)
        case let .modifierChord(key, modifiers): return name(key) + " " + symbols(modifiers)
        case let .keyCombo(code, modifiers): return symbols(modifiers) + keyLabel(code)
        }
    }

    private static func name(_ key: HotkeyBinding.Key) -> String {
        switch key {
        case .fn: "fn"
        case .rightCommand: "Right Command"
        case .rightOption: "Right Option"
        case .rightControl: "Right Control"
        case .rightShift: "Right Shift"
        }
    }

    private static func symbols(_ modifiers: Set<HotkeyBinding.Modifier>) -> String {
        let symbols: [HotkeyBinding.Modifier: String] = [.control: "⌃", .option: "⌥", .shift: "⇧", .command: "⌘"]
        return HotkeyBinding.Modifier.allCases.filter(modifiers.contains).compactMap { symbols[$0] }.joined()
    }

    private static func keyLabel(_ code: Int) -> String {
        if let number = HotkeyBinding.functionKeys[code] { return "F\(number)" }
        let fixed = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc", 117: "⌦",
                     123: "←", 124: "→", 125: "↓", 126: "↑"]
        if let name = fixed[code] { return name }
        let fallback = "Key \(code)"
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return fallback }
        var deadKey: UInt32 = 0
        var count = 0
        var output = [UniChar](repeating: 0, count: 8)
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                    &deadKey, output.count, &count, &output)
        guard status == noErr, count > 0 else { return fallback }
        let name = String(utf16CodeUnits: output, count: count)
        return name.rangeOfCharacter(from: .controlCharacters) == nil ? name.uppercased() : fallback
    }
}
