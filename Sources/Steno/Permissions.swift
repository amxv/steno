@preconcurrency import ApplicationServices
import AVFoundation
import AppKit
import SwiftUI
import OSLog
import StenoCore

struct PermissionStatus: Equatable {
    var accessibility = AXIsProcessTrusted()
    var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    var fnUsage = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? Int

    var microphoneText: String {
        switch microphone {
        case .authorized: "Granted"
        case .notDetermined: "Not yet requested"
        case .denied: "Denied"
        case .restricted: "Restricted"
        @unknown default: "Unknown"
        }
    }
}

final class Permissions: ObservableObject {
    @Published private(set) var status = PermissionStatus()
    @Published var tapUnavailable = false
    @Published var requestedAccessibility = false
    @Published var relaunchError: String?
    private let log = Logger(subsystem: "com.amxv.steno", category: "permissions")

    func refresh() {
        let next = PermissionStatus()
        guard next != status else { return }
        log.info("Permissions changed, Accessibility \(next.accessibility, privacy: .public), microphone \(next.microphoneText, privacy: .public)")
        status = next
    }

    func requestMicrophone() {
        if status.microphone == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        } else {
            Self.openSettings("com.apple.preference.security?Privacy_Microphone")
        }
    }

    func requestAccessibility() {
        requestedAccessibility = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        Self.openSettings("com.apple.preference.security?Privacy_Accessibility")
        refresh()
    }

    static func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }

    func relaunch() {
        // Wait for the old process (and its single-instance lock) before LaunchServices starts the new one.
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open -n "$2""#,
                             "steno-relaunch", String(getpid()), Bundle.main.bundlePath]
        do { try process.run(); NSApp.terminate(nil) }
        catch { relaunchError = "Could not relaunch steno. Quit and open it again." }
    }
}

struct PermissionsView: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var app: AppModel

    var body: some View {
        Form {
            LabeledContent("Microphone", value: permissions.status.microphoneText)
            Button(permissions.status.microphone == .notDetermined ? "Allow Microphone…" : "Open Microphone Settings…") {
                permissions.requestMicrophone()
            }
            LabeledContent("Accessibility", value: permissions.status.accessibility ? "Granted" : "Not granted")
            Button("Open Accessibility Settings…") { permissions.requestAccessibility() }
            if permissions.tapUnavailable || (permissions.requestedAccessibility && !permissions.status.accessibility) {
                Text("If you have granted Accessibility and the hotkey is unavailable, relaunch steno.")
                Button("Relaunch steno") { permissions.relaunch() }
            }
            if let error = permissions.relaunchError { Text(error) }
            if app.settings.hotkey == .modifierTap(.fn) && permissions.status.fnUsage != 0 {
                Text("To use fn for dictation alone, set “Press 🌐 key to” to “Do Nothing”. Otherwise macOS can trigger its own action too.")
                Button("Open Keyboard Settings…") { Permissions.openSettings("com.apple.Keyboard-Settings.extension") }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, minHeight: 310)
    }
}
