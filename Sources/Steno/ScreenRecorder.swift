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
    /// Lets a test copy open the real microphone, and ask for what a recording needs.
    private static let testsMicrophone = ProcessInfo.processInfo.environment["STENO_TEST_MICROPHONE"] == "1"
    /// How long the clipboard waits for the words.
    private static let patience = Duration.seconds(5)

    private let model: AppModel
    private let hud = HUDController()
    /// A message above the pill, so that its buttons stay where they are.
    private let notice = HUDController(above: true)
    private let log = Logger(subsystem: "com.amxv.steno", category: "screen")
    private var session = ScreenSession() { didSet { if session != oldValue { onStateChange?() } } }
    var state: ScreenSession.State { session.state }
    var microphone: ScreenSession.Microphone { session.microphone }
    var isFilming: Bool { session.isFilming }
    /// Nothing is recorded, transcribed or shown. The words of a clip can come after its path was pasted.
    var isIdle: Bool { state == .idle && !isFinishing && !hud.showsMessage && !notice.showsMessage }
    private var isFinishing = false
    private(set) var last: Clip?
    var onStateChange: (() -> Void)?

    private var process: Process?
    private var control: RecorderControl?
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
    func clearMessage() {
        notice.clearMessage()
        if state == .idle { hud.clearMessage() }
    }

    func copyVideo() {
        guard let last else { return }
        Paster.board.clearContents()
        Paster.board.writeObjects([last.video as NSURL])
        hud.show(.toast("Video copied"))
    }

    private func remove(_ clip: Clip) throws {
        guard FileManager.default.fileExists(atPath: clip.folder.path) else { return }
        try FileManager.default.removeItem(at: clip.folder)
    }

    private func record() async {
        guard RunningFiles.path() != nil else { return hud.show(.error(.filesDeleted)) }
        guard let helper = Self.helper else { return hud.show(.error("This build of steno has no screen recorder.")) }
        guard CGPreflightScreenCaptureAccess() else {
            if !Places.current.isTestCopy || Self.testsMicrophone { _ = CGRequestScreenCaptureAccess() }
            return hud.show(.error(Problem("Screen Recording is off.", missing: .screenRecording)))
        }
        guard session.start() else { return }
        notice.clearMessage()
        // Asking again costs time, also when the answer is known.
        let microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        // A test copy leaves it alone unless asked, because opening it can change the sound of a headset.
        case _ where Places.current.isTestCopy && !Self.testsMicrophone: false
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
            show(.problem(Problem("\(problem) \(error.localizedDescription)")))
        }
    }

    private struct Failure: LocalizedError { let errorDescription: String? }
    private struct Event: Decodable { let event: String }

    /// Returns once kine ended, with its message if it saved nothing.
    private func run(_ helper: URL, into clip: Clip, microphone: Bool) async throws -> String? {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = helper
        // The display with the pointer, wherever it goes. A test copy films the Mac's own.
        let display = Places.current.isTestCopy ? NSScreen.builtIn.map { ["--display", String($0.displayID)] } : nil
        process.arguments = ["record", clip.folder.path, "--events", "--stop-with-parent", "--system-audio", "--control", "--exclude", String(getpid()), "--seconds", String(Self.longest)] + (display ?? ["--follow"]) + (microphone ? ["--microphone"] : [])
        let control = RecorderControl()
        process.standardInput = control.input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        self.process = process
        self.control = control
        filmed = clip
        if !Places.current.isTestCopy { pages = PageNames() }
        // Only now, because drawing it takes longer than starting kine.
        hud.show(.working("Starting"))
        defer {
            self.process = nil
            self.control = nil
            filmed = nil
        }
        async let complaint = Self.text(of: errors.fileHandleForReading)
        var complete = false
        for try await line in output.fileHandleForReading.bytes.lines {
            switch try? JSONDecoder().decode(Event.self, from: Data(line.utf8)).event {
            case "ready" where session.ready(hasMicrophone: microphone):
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
        if !Places.current.isTestCopy { clicks = ClickWatcher() }
        if speaks { probe.begin(model.transcriptionPipeline) {} }
        showTime()
        // It stays when the recording ends, also for someone who discards it to turn the microphone on.
        if model.reminders.remind(of: .microphone, granted: speaks) == .full { notice.show(.error(.noMicrophone)) }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .recording else { return }
                self.showTime()
            }
        }
    }

    /// Mid-recording, as often as the user likes. kine leaves silence where the microphone is off, so the
    /// video, the transcript and the pasted text have nothing of what was said.
    func switchMicrophone() {
        let now = ProcessInfo.processInfo.systemUptime
        guard let control, state == .recording else { return }
        if let problem = session.switchMicrophone({ control.setMicrophone(on: $0, at: now) }) {
            log.error("kine did not take the microphone switch")
            notice.show(.error(problem))
        }
        showTime()
    }

    private func showTime() {
        hud.show(.screen(elapsed: Date.now.timeIntervalSince(began), microphone: session.microphone,
                         switchMicrophone: { [weak self] in self?.switchMicrophone() }, end: { [weak self] in self?.end($0) }))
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
        isFinishing = true
        completion = Task {
            defer { isFinishing = false }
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
        let words = inTime.map(Self.words) ?? .late
        let delivery: ClipNotice.Delivery
        let copied: Int
        if let download {
            _ = Paster.copy(text)
            copied = Paster.board.changeCount
            delivery = await download.value.map { .downloadFailed($0) } ?? .downloaded
        } else {
            let target = await Paster.find()
            let pasted = Paster.put(text, into: target) == true
            copied = Paster.board.changeCount
            // A failed transcription is the bigger news, and leaves no room for the reminder.
            let blocked: Reminder? = if case .failed = words { nil } else {
                model.reminders.remind(of: .accessibility, granted: target.focus.accessible)
            }
            delivery = pasted ? .pasted : .copied(blocked)
        }
        reset()
        let outcome = ClipNotice(delivery, length: Clip.clock(timeline.seconds), words: words)
        show(outcome)
        guard inTime == nil else { return }
        await waiting.value
        guard !Task.isCancelled, let inTime, Paster.board.changeCount == copied else { return }
        _ = Paster.copy(clip.text(timeline, notes: inTime))
        // With a problem on screen the words come quietly.
        guard state == .idle, case .done = outcome else { return }
        if case .failed(let reason) = Self.words(inTime) {
            show(.problem(Problem("Copied without your words. \(reason)")))
        } else { show(.done("Copied with your words")) }
    }

    private static func words(_ notes: Clip.Notes) -> ClipNotice.Words {
        switch notes.speechState {
        case .none: .none
        case .failed: .failed(notes.speechError ?? "")
        case .pending, .done: .included
        }
    }

    private func show(_ outcome: ClipNotice) {
        switch outcome {
        case .done(let text): hud.show(.toast(text))
        case .problem(let problem):
            // It can be taller than the pill, and would reach under the message above.
            notice.clearMessage()
            hud.show(.error(problem))
        }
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
