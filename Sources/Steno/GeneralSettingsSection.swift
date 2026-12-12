import AppKit
import Carbon.HIToolbox
import ServiceManagement
import StenoCore
import SwiftUI

final class GeneralSettingsControls: ObservableObject {
    weak var monitor: EventTapMonitor?
    @Published private(set) var capturing: Shortcut?
    enum Shortcut { case dictation, audio }
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var message = ""
    private var captureID = UUID()
    private let app: AppModel

    init(app: AppModel) { self.app = app }

    func begin(_ shortcut: Shortcut) {
        guard let monitor, monitor.isEnabled else {
            message = "Allow Accessibility in Permissions to record a hotkey."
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
                    let other = shortcut == .audio ? app.settings.hotkey : app.settings.audioHotkey
                    guard binding != other else {
                        message = "Choose a different shortcut for each action."
                        return
                    }
                    try app.save {
                        if shortcut == .audio { $0.audioHotkey = binding }
                        else { $0.hotkey = binding }
                    }
                    self.monitor?.setShortcuts(RecordingShortcuts(settings: app.settings))
                } catch { message = error.localizedDescription }
            case .invalid: message = "Use fn, a right modifier, a modified key, or F13 through F20."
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

    /// A login item can drop when the bundle moves, as from ~/.local/bin to /Applications. Register
    /// it again if the user turned launch at login on and macOS no longer lists it.
    func restoreLogin() {
        if app.settings.launchAtLogin, SMAppService.mainApp.status == .notRegistered { setLogin(true) }
    }

    func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        defer { refreshLogin() }
        do {
            if enabled, service.status != .enabled, service.status != .requiresApproval {
                try service.register()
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
            shortcut(.audio, "Audio shortcut", "Tap to record, then tap again to save in ~/Music/steno and copy the path.", app.settings.audioHotkey)
            Toggle(isOn: Binding(get: { app.settings.copyDictationAudioPath }, set: { controls.setRecordingOption(\.copyDictationAudioPath, $0) })) {
                Text("Copy audio path after dictation")
                Text("Paste the transcript, save each recording in ~/Music/steno and leave the file path on the clipboard.")
            }
            Toggle(isOn: Binding(get: { app.settings.includeSystemAudio }, set: { controls.setRecordingOption(\.includeSystemAudio, $0) })) {
                Text("Include system audio")
                Text("Record your mic and sound from all apps. Playback stays on. Dictation sends both to your transcription provider. Audio messages stay local.")
            }
            if !controls.message.isEmpty { SettingsMessage(controls.message) }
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
    init(_ text: String) { self.text = text }

    var body: some View {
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
        case .modifierTap(let key):
            switch key {
            case .fn: return "fn"
            case .rightCommand: return "Right Command"
            case .rightOption: return "Right Option"
            case .rightControl: return "Right Control"
            case .rightShift: return "Right Shift"
            }
        case let .keyCombo(code, modifiers):
            let symbols: [HotkeyBinding.Modifier: String] = [.control: "⌃", .option: "⌥", .shift: "⇧", .command: "⌘"]
            return HotkeyBinding.Modifier.allCases.filter(modifiers.contains).compactMap { symbols[$0] }.joined() + keyLabel(code)
        }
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
