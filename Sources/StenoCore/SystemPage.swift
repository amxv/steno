import Foundation

/// A page of System Settings where the user gives steno a permission. Every message about a missing
/// permission takes its words and its link from here.
public enum SystemPage: CaseIterable, Sendable {
    case microphone, accessibility, screenRecording, systemAudio, filesAndFolders

    public var url: URL {
        let anchor = switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .screenRecording: "ScreenCapture"
        // The same page as Screen Recording, which has a second list for audio alone.
        case .systemAudio: "AudioCapture"
        case .filesAndFolders: "FilesAndFolders"
        }
        return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_\(anchor)")!
    }

    /// The title macOS gives the page.
    public var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility:
            if #available(macOS 27, *) { "Device Control and Data Access" } else { "Accessibility" }
        case .screenRecording, .systemAudio: "Screen & System Audio Recording"
        case .filesAndFolders: "Files & Folders"
        }
    }

    /// macOS gives a running app these only after it starts again.
    public var needsRestart: Bool { self == .screenRecording || self == .systemAudio }

    /// What to do, in words, for when the button is gone or the message is read in a terminal.
    public var instruction: String {
        "Allow steno in System Settings → Privacy & Security → \(title)\(needsRestart ? ", then reopen steno" : "")."
    }
}

/// Something that went wrong, with the page that fixes it when a permission is missing.
public struct Problem: Equatable, Sendable {
    public let text: String
    public let page: SystemPage?
    public init(_ text: String, page: SystemPage? = nil) {
        self.text = text
        self.page = page
    }
    /// `next` is what to do once the permission is on.
    public init(_ text: String, missing page: SystemPage, then next: String? = nil) {
        let instruction = next.map { "\(page.instruction.dropLast()), then \($0)." } ?? page.instruction
        self.init("\(text)\n\(instruction)", page: page)
    }

    /// Without its files macOS can't tell that it is steno, and the recording would be silent. See `RunningFiles`.
    public static let filesDeleted = Problem("steno can't record, because its files were deleted while it was open. Quit steno and open it again.")
}
