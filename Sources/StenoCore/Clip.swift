import Foundation

/// A screen recording: a folder with video.mp4, stills, the recorder's timeline.json and steno's
/// notes.json. The recorder defines the first three, see https://github.com/amxv/kinescope.
public struct Clip: Sendable {
    public static let library = URL.moviesDirectory.appending(path: "steno", directoryHint: .isDirectory)
    /// Saving keeps only this many clips in the library, the newest.
    public static let kept = 20

    /// The parts of timeline.json that steno uses.
    public struct Timeline: Decodable, Sendable {
        public struct Flicker: Codable, Sendable {
            public struct Area: Codable, Sendable, Hashable { public let x, y, w, h: Int }
            public let at: Double
            public let seconds: Double
            public let area: Area
        }
        public let started_at: Double
        public let seconds: Double
        public let audio: [String]
        public let flickers: [Flicker]
    }

    /// What steno knows about a clip and the recorder does not. Times are seconds in the video.
    public struct Notes: Codable, Sendable, Equatable {
        public struct Phrase: Codable, Sendable, Equatable {
            public let at: Double
            public let text: String
            public init(at: Double, text: String) { self.at = at; self.text = text }
        }
        public struct Click: Codable, Sendable, Equatable {
            public let at: Double
            /// Such as `"Save" button in Finder`.
            public let on: String
            public let right: Bool
            public init(at: Double, on: String, right: Bool) { self.at = at; self.on = on; self.right = right }
        }
        /// `none` without a microphone, `pending` until the words are in `speech`.
        public enum SpeechState: String, Codable, Sendable { case none, pending, done, failed }
        public var speech: [Phrase]
        public var clicks: [Click]
        public var speechState: SpeechState
        public var speechError: String?
        public init(speech: [Phrase] = [], clicks: [Click] = [], speechState: SpeechState = .done, speechError: String? = nil) {
            self.speech = speech
            self.clicks = clicks
            self.speechState = speechState
            self.speechError = speechError
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            speech = try c.decodeIfPresent([Phrase].self, forKey: .speech) ?? []
            clicks = try c.decodeIfPresent([Click].self, forKey: .clicks) ?? []
            speechState = try c.decodeIfPresent(SpeechState.self, forKey: .speechState) ?? .done
            speechError = try c.decodeIfPresent(String.self, forKey: .speechError)
        }
    }

    public let folder: URL
    public init(folder: URL) { self.folder = folder }
    public var video: URL { folder.appending(path: "video.mp4") }

    public func timeline() throws -> Timeline {
        try JSONDecoder().decode(Timeline.self, from: Data(contentsOf: folder.appending(path: "timeline.json")))
    }

    public func notes() throws -> Notes {
        try JSONDecoder().decode(Notes.self, from: Data(contentsOf: folder.appending(path: "notes.json")))
    }

    public func save(_ notes: Notes) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(notes).write(to: folder.appending(path: "notes.json"), options: .atomic)
    }

    /// A folder for a new clip. Names are local times, so they sort and people recognize them.
    public static func new(at date: Date = .now, timeZone: TimeZone = .current, in library: URL = library) -> Clip {
        let style = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            timeZone: timeZone, calendar: .init(identifier: .gregorian))
        return Clip(folder: library.appending(path: date.formatted(style), directoryHint: .isDirectory))
    }

    /// Such as `Screen recording 2026-12-23 at 14.39.00`, from the clip's own name.
    public var title: String {
        guard let name = folder.lastPathComponent.wholeMatch(of: /(\d{4}-\d\d-\d\d)-(\d\d)(\d\d)(\d\d)/) else {
            return "Screen recording \(folder.lastPathComponent)"
        }
        return "Screen recording \(name.1) at \(name.2).\(name.3).\(name.4)"
    }

    /// Copies the video for people, under a name that is still free. It appears there only once it is
    /// whole. The first use can wait for the user to answer macOS, so it never runs on the main thread.
    @concurrent public func export(to directory: URL = .downloadsDirectory) async throws -> URL {
        let fm = FileManager.default
        let staging = directory.appending(path: ".steno-\(UUID().uuidString).mp4")
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: video, to: staging)
        var number = 1
        while true {
            let file = directory.appending(path: number == 1 ? "\(title).mp4" : "\(title) \(number).mp4")
            do {
                try fm.moveItem(at: staging, to: file)
                return file
            } catch CocoaError.fileWriteFileExists { number += 1 }
        }
    }

    /// Why `export` failed, for people. macOS names the staging file, which means nothing to them.
    public static func exportProblem(_ error: any Error) -> Problem {
        switch error {
        case CocoaError.fileWriteNoPermission, CocoaError.fileReadNoPermission:
            Problem(SystemPage.filesAndFolders.instruction, page: .filesAndFolders)
        case CocoaError.fileWriteOutOfSpace: Problem("The disk is full.")
        case CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile: Problem("The folder or the video is missing.")
        default: Problem(error.localizedDescription)
        }
    }

    /// Finished clips, newest first. Other folders are never listed, and so never deleted.
    public static func all(in library: URL = library) -> [Clip] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: library.path)) ?? []
        return names.filter { $0.wholeMatch(of: /\d{4}-\d\d-\d\d-\d{6}/) != nil }.sorted(by: >)
            .map { Clip(folder: library.appending(path: $0, directoryHint: .isDirectory)) }
            .filter { fm.fileExists(atPath: $0.folder.appending(path: "timeline.json").path) }
    }

    public static func prune(in library: URL = library, keeping count: Int = kept) {
        for clip in all(in: library).dropFirst(count) { try? FileManager.default.removeItem(at: clip.folder) }
    }

    /// `latest`, a name in the library or a path.
    public static func find(_ name: String, in library: URL = library) -> Clip? {
        if name == "latest" { return all(in: library).first }
        let folder = name.contains("/") ? URL(filePath: name, directoryHint: .isDirectory)
            : library.appending(path: name, directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: folder.appending(path: "timeline.json").path) ? Clip(folder: folder) : nil
    }

    /// What goes on the clipboard: enough for an agent that has never heard of steno.
    public func text(_ timeline: Timeline, notes: Notes) -> String {
        var lines = ["Screen recording, \(Self.clock(timeline.seconds))", folder.path(percentEncoded: false).trimmingSuffix("/"),
                     "Look closer with `steno clips show \(folder.lastPathComponent)`, see `steno help clips`."]
        switch notes.speechState {
        case .pending: lines.append("What I say in it is still being transcribed. Get it with `steno clips text \(folder.lastPathComponent)`.")
        case .failed: lines.append("What I say in it could not be transcribed: \(notes.speechError ?? "unknown error")")
        case .none, .done: break
        }
        var events = notes.speech.map { ($0.at, $0.text) }
        events += notes.clicks.map { ($0.at, "[\($0.right ? "right-clicked" : "clicked") \($0.on)]") }
        // What blinks in one place again and again is meant to. `steno clips show` lists all.
        let places = Dictionary(grouping: timeline.flickers, by: \.area).values.filter { $0.count < 3 }.joined()
        if places.count <= 5 { events += places.map { ($0.at, "[something flickered]") } }
        guard !events.isEmpty else { return lines.joined(separator: "\n") }
        lines.append("")
        lines += events.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }
            .map { "\(Self.clock($0.element.0))  \($0.element.1)" }
        return lines.joined(separator: "\n")
    }

    public static func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
