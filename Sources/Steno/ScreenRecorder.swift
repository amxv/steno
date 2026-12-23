import AppKit
import AVFoundation
import OSLog
import StenoCore

/// Records the display under the pointer with kine, a separate program inside the bundle that
/// runs only while it records, so steno stays small and a failed recording can't take it down.
/// The clip's path and text go to the clipboard for a coding agent.
final class ScreenRecorder {
    enum State { case idle, starting, recording, saving }

    /// Nil in a build without the recorder.
    static let helper: URL? = {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/kine")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }()
    static let longest = 20 * 60

    private let model: AppModel
    private let hud = HUDController()
    private let log = Logger(subsystem: "com.amxv.steno", category: "screen")
    private(set) var state = State.idle { didSet { onStateChange?() } }
    private(set) var last: Clip?
    var onStateChange: (() -> Void)?

    private var process: Process?
    private var clicks: ClickWatcher?
    private var ticker: Timer?
    private var began = Date.now
    private var discarding = false
    private var transcription: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        last = Clip.all().first
    }

    func toggle() {
        switch state {
        case .idle: Task { await record() }
        case .starting, .recording: stop()
        case .saving: hud.pulse()
        }
    }

    func discard() {
        guard state == .starting || state == .recording else { return }
        discarding = true
        stop()
    }

    /// kine finishes the clip on its own after steno is gone.
    func quit() {
        process?.interrupt()
        transcription?.cancel()
    }

    /// Dictation is off meanwhile, because the clip already has what the user says.
    func remindHowToStop() {
        hud.show(.toast("Recording the screen. Dictation is off until you stop."))
    }

    func copyVideo() {
        guard let last else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([last.video as NSURL])
        hud.show(.toast("Video copied"))
    }

    private func stop() {
        guard state != .saving else { return }
        state = .saving
        ticker?.invalidate()
        clicks?.stop()
        process?.interrupt()
        hud.show(.working(discarding ? "Discarding" : "Saving"))
    }

    private func record() async {
        guard let helper = Self.helper else { return hud.show(.error("This build of steno has no screen recorder.")) }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            return hud.show(.error("Allow Screen Recording in Settings → Permissions, then reopen steno."))
        }
        state = .starting
        discarding = false
        // Shown first, so that steno has a window for kine to leave out of the picture.
        hud.show(.working("Starting"))
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        guard state == .starting else { return reset() }
        let clip = Clip.new()
        do {
            try FileManager.default.createDirectory(at: Clip.library, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let error = try await run(helper, into: clip, microphone: microphone)
            guard !discarding else {
                try? FileManager.default.removeItem(at: clip.folder)
                reset()
                return hud.show(.toast("Discarded"))
            }
            if let error { throw Failure(errorDescription: error) }
            try finish(clip, microphone: microphone)
        } catch {
            log.error("Screen recording failed: \(error.localizedDescription, privacy: .public)")
            reset()
            hud.show(.error("Screen recording failed. \(error.localizedDescription)"))
        }
    }

    private struct Failure: LocalizedError { let errorDescription: String? }
    private struct Event: Decodable { let event: String }

    /// Returns once kine ended, with its message if it saved nothing.
    private func run(_ helper: URL, into clip: Clip, microphone: Bool) async throws -> String? {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = helper
        process.arguments = ["record", clip.folder.path, "--events", "--stop-with-parent", "--system-audio",
                             "--exclude", String(getpid()), "--seconds", String(Self.longest)] + (microphone ? ["--microphone"] : [])
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        self.process = process
        defer { self.process = nil }
        async let complaint = Self.text(of: errors.fileHandleForReading)
        var complete = false
        for try await line in output.fileHandleForReading.bytes.lines {
            switch try? JSONDecoder().decode(Event.self, from: Data(line.utf8)).event {
            case "ready" where state == .starting: recordingBegan()
            case "complete": complete = true
            default: break
            }
        }
        let message = await complaint
        ticker?.invalidate()
        clicks?.stop()
        if complete { return nil }
        return message.replacingOccurrences(of: "kine: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @concurrent private nonisolated static func text(of handle: FileHandle) async -> String {
        String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    private func recordingBegan() {
        state = .recording
        began = .now
        clicks = ClickWatcher()
        hud.show(.screen(elapsed: 0))
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .recording else { return }
                self.hud.show(.screen(elapsed: Date.now.timeIntervalSince(self.began)))
            }
        }
    }

    private func finish(_ clip: Clip, microphone: Bool) throws {
        let timeline = try clip.timeline()
        let named = (clicks?.clicks ?? []).compactMap { click -> Clip.Notes.Click? in
            let at = click.time.timeIntervalSince1970 - timeline.started_at
            return (0...timeline.seconds).contains(at) ? .init(at: at, on: click.on, right: click.right) : nil
        }
        let notes = Clip.Notes(clicks: named)
        try clip.save(notes)
        last = clip
        Clip.prune()
        let copied = copy(clip.text(timeline, notes: notes, speech: microphone ? .pending : .none))
        reset()
        hud.show(.toast("Copied, \(Clip.clock(timeline.seconds))"))
        log.info("Screen clip saved, \(timeline.seconds, privacy: .public) s")
        if microphone, let track = timeline.audio.firstIndex(of: "microphone") {
            transcribe(clip, track: track, timeline: timeline, notes: notes, copied: copied)
        }
    }

    /// The path is ready at once. The words follow, and replace the text on the clipboard unless
    /// the user has copied something else since.
    private func transcribe(_ clip: Clip, track: Int, timeline: Clip.Timeline, notes: Clip.Notes, copied: Int) {
        let pipeline = model.transcriptionPipeline
        transcription = Task {
            var notes = notes
            var speech = Clip.Speech.done
            do {
                notes.speech = try await ClipTranscriber.transcribe(clip.video, track: track, pipeline: pipeline)
                    .map { .init(at: $0.at, text: model.correct($0.text)) }
                try clip.save(notes)
            } catch is CancellationError {
                return
            } catch {
                log.error("Clip transcription failed: \(error.localizedDescription, privacy: .public)")
                speech = .failed(error.localizedDescription)
            }
            guard NSPasteboard.general.changeCount == copied else { return }
            _ = copy(clip.text(timeline, notes: notes, speech: speech))
            guard state == .idle else { return }
            if case .failed(let why) = speech { hud.show(.error("Copied without your words. \(why)")) }
            else if !notes.speech.isEmpty { hud.show(.toast("Copied with your words")) }
        }
    }

    private func copy(_ text: String) -> Int {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return NSPasteboard.general.changeCount
    }

    private func reset() {
        ticker?.invalidate()
        ticker = nil
        clicks?.stop()
        clicks = nil
        hud.hide()
        state = .idle
    }
}
