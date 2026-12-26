import AppKit
import AVFoundation
import OSLog
import StenoCore

/// Records the display under the pointer with kine, a separate program inside the bundle that
/// runs only while it records, so steno stays small and a failed recording can't take it down.
/// The clip's path and text go to the clipboard for a coding agent.
final class ScreenRecorder {
    /// Nil in a build without the recorder.
    static let helper: URL? = {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/kine")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }()
    static let longest = 20 * 60
    /// How long the clipboard waits for the words.
    private static let patience = Duration.seconds(5)

    private let model: AppModel
    private let hud = HUDController()
    private let log = Logger(subsystem: "com.amxv.steno", category: "screen")
    private var session = ScreenSession() { didSet { if session != oldValue { onStateChange?() } } }
    var state: ScreenSession.State { session.state }
    var isFilming: Bool { session.isFilming }
    private(set) var last: Clip?
    var onStateChange: (() -> Void)?

    private var process: Process?
    private var filmed: Clip?
    private var clicks: ClickWatcher?
    private var pages: PageNames?
    /// Opens the providers' connections while the user speaks, as for a dictation.
    private let probe = RecordingProbe()
    private var ticker: Timer?
    private var began = Date.now
    private var speaks = false
    private var asked = ContinuousClock.now
    private var completion: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        last = Clip.all().first
    }

    func toggle() {
        switch state {
        case .idle:
            asked = .now
            Task { await record() }
        case .starting, .recording: end(.clip)
        case .saving: hud.pulse()
        }
    }

    func end(_ ending: ScreenSession.Ending) {
        guard session.end(ending) else { return }
        ticker?.invalidate()
        stopWatching()
        process?.interrupt()
        hud.show(.working(ending == .discard ? "Discarding" : "Saving"))
    }

    /// kine finishes the clip on its own after steno is gone. A discarded one must not be left behind.
    func quit() {
        stopWatching()
        if session.ending == .discard, let process, let filmed {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            do { try remove(filmed) } catch {
                log.error("Discarded clip was not removed: \(error.localizedDescription, privacy: .public)")
            }
        } else {
            process?.interrupt()
        }
        completion?.cancel()
    }

    func remindHowToStop() {
        hud.show(.toast("Recording the screen. Tap your dictation shortcut to stop."))
    }

    /// Makes room for the indicator of a dictation.
    func clearMessage() { if state == .idle { hud.clearMessage() } }

    func copyVideo() {
        guard let last else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([last.video as NSURL])
        hud.show(.toast("Video copied"))
    }

    private func remove(_ clip: Clip) throws {
        guard FileManager.default.fileExists(atPath: clip.folder.path) else { return }
        try FileManager.default.removeItem(at: clip.folder)
    }

    private func record() async {
        guard let helper = Self.helper else { return hud.show(.error("This build of steno has no screen recorder.")) }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            return hud.show(.error(Problem("Screen Recording is off.", missing: .screenRecording)))
        }
        guard session.start() else { return }
        // Asking again costs time, also when the answer is known.
        let microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
        speaks = microphone
        guard state == .starting else { return reset() }
        let clip = Clip.new()
        do {
            try FileManager.default.createDirectory(at: Clip.library, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let error = try await run(helper, into: clip, microphone: microphone)
            guard session.ending != .discard else {
                try remove(clip)
                reset()
                return hud.show(.toast("Discarded"))
            }
            if let error { throw Failure(errorDescription: error) }
            try finish(clip, microphone: microphone)
        } catch {
            let problem = session.ending == .discard ? "The recording could not be discarded." : "Screen recording failed."
            log.error("\(problem, privacy: .public) \(error.localizedDescription, privacy: .public)")
            reset()
            hud.show(.error("\(problem) \(error.localizedDescription)"))
        }
    }

    private struct Failure: LocalizedError { let errorDescription: String? }
    private struct Event: Decodable { let event: String }

    /// Returns once kine ended, with its message if it saved nothing.
    private func run(_ helper: URL, into clip: Clip, microphone: Bool) async throws -> String? {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = helper
        process.arguments = ["record", clip.folder.path, "--events", "--stop-with-parent", "--system-audio",
                             "--follow", "--exclude", String(getpid()), "--seconds", String(Self.longest)] + (microphone ? ["--microphone"] : [])
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        self.process = process
        filmed = clip
        pages = PageNames()
        // Only now, because drawing it takes longer than starting kine.
        hud.show(.working("Starting"))
        defer {
            self.process = nil
            filmed = nil
        }
        async let complaint = Self.text(of: errors.fileHandleForReading)
        var complete = false
        for try await line in output.fileHandleForReading.bytes.lines {
            switch try? JSONDecoder().decode(Event.self, from: Data(line.utf8)).event {
            case "ready" where session.ready():
                let waited = asked.duration(to: .now).secondsValue
                log.info("Screen recording began after \(waited, privacy: .public) s")
                recordingBegan()
            case "complete": complete = true
            default: break
            }
        }
        session.ended()
        let message = await complaint
        ticker?.invalidate()
        stopWatching()
        if complete { return nil }
        return message.replacingOccurrences(of: "kine: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @concurrent private nonisolated static func text(of handle: FileHandle) async -> String {
        String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    private func recordingBegan() {
        began = .now
        clicks = ClickWatcher()
        if speaks { probe.begin(model.transcriptionPipeline) {} }
        showTime()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .recording else { return }
                self.showTime()
            }
        }
    }

    private func showTime() {
        hud.show(.screen(elapsed: Date.now.timeIntervalSince(began), end: { [weak self] in self?.end($0) }))
    }

    private func finish(_ clip: Clip, microphone: Bool) throws {
        let timeline = try clip.timeline()
        var notes = Clip.Notes()
        for click in clicks?.clicks ?? [] {
            let at = click.time.timeIntervalSince1970 - timeline.started_at
            guard (0...timeline.seconds).contains(at) else { continue }
            notes.clicks.append(.init(at: at, on: click.on, right: click.right))
        }
        let track = microphone ? timeline.audio.firstIndex(of: "microphone") : nil
        notes.speechState = track == nil ? Clip.Notes.SpeechState.none : .pending
        try clip.save(notes)
        last = clip
        Clip.prune()
        log.info("Screen clip saved, \(timeline.seconds, privacy: .public) s")
        hud.show(.working(track == nil ? "Saving" : "Transcribing"))
        let download = session.ending == .download ? Task { await self.download(clip) } : nil
        completion = Task {
            let work = Task { await complete(clip, track: track, timeline: timeline, notes: notes) }
            await withTaskCancellationHandler { await deliver(clip, timeline: timeline, saved: notes, when: work, download: download) } onCancel: { work.cancel() }
        }
    }

    /// Pastes and copies the clip with the words, like a dictation. If they take too long that
    /// happens without them, and the clipboard gets them later, unless the user has copied something
    /// else since. A download only copies them, and says so once the video is in Downloads.
    private func deliver(_ clip: Clip, timeline: Clip.Timeline, saved: Clip.Notes, when work: Task<Clip.Notes, Never>,
                         download: Task<Problem?, Never>?) async {
        var inTime: Clip.Notes?
        let waiting = Task { inTime = await work.value }
        let deadline = ContinuousClock.now + Self.patience
        while inTime == nil, ContinuousClock.now < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled else { return }
        let text = clip.text(timeline, notes: inTime ?? saved)
        var done = "Saved to Downloads"
        var problem: Problem?
        let copied: Int
        if let download {
            _ = Paster.copy(text)
            copied = NSPasteboard.general.changeCount
            problem = await download.value
        } else {
            done = Paster.put(text, into: await Paster.find()) == true ? "Pasted" : "Copied"
            copied = NSPasteboard.general.changeCount
        }
        reset()
        done += ", \(Clip.clock(timeline.seconds))"
        if let problem {
            hud.show(.error("Could not save to Downloads. The clip is in ~/\u{2060}Movies/\u{2060}steno.\n\(problem.text)", problem.page))
        } else if let inTime { return report(inTime, done, download: download != nil) }
        if problem == nil { hud.show(.toast("\(done). Your words will be on the clipboard")) }
        await waiting.value
        // With a problem on screen the words come quietly.
        guard !Task.isCancelled, let inTime, NSPasteboard.general.changeCount == copied else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clip.text(timeline, notes: inTime), forType: .string)
        if state == .idle, problem == nil { report(inTime, "Copied with your words") }
    }

    private func report(_ notes: Clip.Notes, _ words: String, download: Bool = false) {
        if case .failed = notes.speechState {
            hud.show(.error("\(download ? "Saved to Downloads, copied" : "Copied") without your words. \(notes.speechError ?? "")"))
        }
        else { hud.show(.toast(words)) }
    }

    /// Returns what went wrong, if anything.
    private func download(_ clip: Clip) async -> Problem? {
        do {
            _ = try await clip.export()
            return nil
        } catch {
            log.error("Download failed: \(error.localizedDescription, privacy: .public)")
            return Clip.exportProblem(error)
        }
    }

    /// Finds out what was said, and saves it.
    private func complete(_ clip: Clip, track: Int?, timeline: Clip.Timeline, notes: Clip.Notes) async -> Clip.Notes {
        let began = ContinuousClock.now
        var notes = notes
        if let track {
            do {
                let heard = try await ClipTranscriber.transcribe(clip.video, track: track, pipeline: model.transcriptionPipeline, probe: probe)
                    .map { Clip.Notes.Phrase(at: $0.at, text: model.correct($0.text)) }
                notes.speech = await model.clean(heard)
                notes.speechState = .done
            } catch is CancellationError {
                return notes
            } catch {
                log.error("Clip transcription failed: \(error.localizedDescription, privacy: .public)")
                notes.speechState = .failed
                notes.speechError = error.localizedDescription
            }
        }
        log.info("Screen clip complete after \(began.duration(to: .now).secondsValue, privacy: .public) s, speech \(notes.speechState.rawValue, privacy: .public)")
        do { try clip.save(notes) } catch {
            log.error("Clip notes failed: \(error.localizedDescription, privacy: .public)")
        }
        return notes
    }

    private func stopWatching() {
        clicks?.stop()
        pages?.stop()
    }

    private func reset() {
        ticker?.invalidate()
        ticker = nil
        stopWatching()
        clicks = nil
        pages = nil
        hud.hide()
        session.reset()
    }
}
