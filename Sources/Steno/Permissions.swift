@preconcurrency import ApplicationServices
import AVFoundation
import AppKit
import SwiftUI
import OSLog
import StenoCore

struct PermissionStatus: Equatable {
    var accessibility = AXIsProcessTrusted()
    var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    /// Lets screen context include a screenshot. macOS applies a new grant after relaunch.
    var screenRecording = CGPreflightScreenCaptureAccess()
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
    @Published var requestedScreenRecording = false
    @Published var relaunchError: String?
    private let log = Logger(subsystem: "com.amxv.steno", category: "permissions")

    func refresh() {
        let next = PermissionStatus()
        guard next != status else { return }
        log.info("Permissions changed, Accessibility \(next.accessibility, privacy: .public), microphone \(next.microphoneText, privacy: .public), Screen Recording \(next.screenRecording, privacy: .public)")
        status = next
    }

    func requestMicrophone() {
        if status.microphone == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        } else {
            Self.open(.microphone)
        }
    }

    func requestAccessibility() {
        requestedAccessibility = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        Self.open(.accessibility)
        refresh()
    }

    /// The first request shows the system prompt and lists steno in Screen & System
    /// Audio Recording; later ones open that list.
    func requestScreenRecording() {
        requestedScreenRecording = true
        if status.screenRecording || !CGRequestScreenCaptureAccess() {
            Self.open(.screenRecording)
        }
        refresh()
    }

    static func open(_ page: SystemPage) { NSWorkspace.shared.open(page.url) }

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

/// The Permissions pane in Settings.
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
            if !permissions.status.accessibility, SystemPage.accessibility.title != "Accessibility" {
                Text("macOS calls this page “\(SystemPage.accessibility.title)”.")
            }
            Button("Open Accessibility Settings…") { permissions.requestAccessibility() }
            LabeledContent {
                Text(permissions.status.screenRecording ? "Granted" : "Not granted")
            } label: {
                Text("Screen Recording")
                Text("Optional. Lets screen context send cleanup a screenshot of the window you dictate into.")
            }
            Button(permissions.status.screenRecording ? "Open Screen Recording Settings…" : "Allow Screen Recording…") {
                permissions.requestScreenRecording()
            }
            if permissions.tapUnavailable || (permissions.requestedAccessibility && !permissions.status.accessibility) {
                Text("If you have granted Accessibility and the hotkey is unavailable, relaunch steno.")
                Button("Relaunch steno") { permissions.relaunch() }
            } else if permissions.requestedScreenRecording && !permissions.status.screenRecording {
                Text("macOS applies Screen Recording after steno relaunches.")
                Button("Relaunch steno") { permissions.relaunch() }
            }
            if let error = permissions.relaunchError { Text(error) }
            if app.settings.hotkey == .modifierTap(.fn) && permissions.status.fnUsage != 0 {
                Text("To use fn for dictation alone, set “Press 🌐 key to” to “Do Nothing”. Otherwise macOS can trigger its own action too.")
                Button("Open Keyboard Settings…") { Permissions.openSettings("com.apple.Keyboard-Settings.extension") }
            }
        }
        .formStyle(.grouped)
    }
}
