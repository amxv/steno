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
    /// How long the clipboard waits for the words.
    private static let patience = Duration.seconds(5)

    private let model: AppModel
    private let hud = HUDController()
    private let log = Logger(subsystem: "com.amxv.steno", category: "screen")
    private(set) var state = State.idle { didSet { onStateChange?() } }
    var isFilming: Bool { state == .starting || state == .recording }
    private(set) var last: Clip?
    var onStateChange: (() -> Void)?

    private var process: Process?
    private var clicks: ClickWatcher?
    /// Opens the providers' connections while the user speaks, as for a dictation.
    private let probe = RecordingProbe()
    private var ticker: Timer?
    private var began = Date.now
    private var discarding = false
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
        case .starting, .recording: stop()
        case .saving: hud.pulse()
        }
    }

    func discard() {
        guard isFilming else { return }
        discarding = true
        stop()
    }

    /// kine finishes the clip on its own after steno is gone.
    func quit() {
        process?.interrupt()
        completion?.cancel()
    }

    func remindHowToStop() {
        hud.show(.toast("Recording the screen. Tap your dictation shortcut to stop."))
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
                             "--follow", "--exclude", String(getpid()), "--seconds", String(Self.longest)] + (microphone ? ["--microphone"] : [])
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        self.process = process
        // Only now, because drawing it takes longer than starting kine.
        hud.show(.working("Starting"))
        defer { self.process = nil }
        async let complaint = Self.text(of: errors.fileHandleForReading)
        var complete = false
        for try await line in output.fileHandleForReading.bytes.lines {
            switch try? JSONDecoder().decode(Event.self, from: Data(line.utf8)).event {
            case "ready" where state == .starting:
                let waited = asked.duration(to: .now).secondsValue
                log.info("Screen recording began after \(waited, privacy: .public) s")
                recordingBegan()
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
        if speaks { probe.begin(model.transcriptionPipeline) {} }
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
        var unnamed: [Int: UnnamedClick] = [:]
        var notes = Clip.Notes()
        for click in clicks?.clicks ?? [] {
            let at = click.time.timeIntervalSince1970 - timeline.started_at
            guard (0...timeline.seconds).contains(at) else { continue }
            let on = switch click.on {
            case .named(let name): name
            case .unnamed(let what): what.described(by: nil)
            }
            if case .unnamed(let what) = click.on { unnamed[notes.clicks.count] = what }
            notes.clicks.append(.init(at: at, on: on, right: click.right))
        }
        let track = microphone ? timeline.audio.firstIndex(of: "microphone") : nil
        notes.speechState = track == nil ? Clip.Notes.SpeechState.none : .pending
        try clip.save(notes)
        last = clip
        Clip.prune()
        log.info("Screen clip saved, \(timeline.seconds, privacy: .public) s")
        hud.show(.working(track == nil ? "Saving" : "Transcribing"))
        completion = Task {
            let work = Task { await complete(clip, track: track, timeline: timeline, notes: notes, unnamed: unnamed) }
            await withTaskCancellationHandler { await deliver(clip, timeline: timeline, saved: notes, when: work) } onCancel: { work.cancel() }
        }
    }

    /// Pastes and copies the clip with the words, like a dictation. If they take too long that
    /// happens without them, and the clipboard gets them later, unless the user has copied something
    /// else since.
    private func deliver(_ clip: Clip, timeline: Clip.Timeline, saved: Clip.Notes, when work: Task<Clip.Notes, Never>) async {
        var inTime: Clip.Notes?
        let waiting = Task { inTime = await work.value }
        let deadline = ContinuousClock.now + Self.patience
        while inTime == nil, ContinuousClock.now < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled else { return }
        let target = await Paster.find()
        let pasted = Paster.put(clip.text(timeline, notes: inTime ?? saved), into: target) == true
        let copied = NSPasteboard.general.changeCount
        reset()
        let done = "\(pasted ? "Pasted" : "Copied"), \(Clip.clock(timeline.seconds))"
        if let inTime { return report(inTime, done) }
        hud.show(.toast("\(done). Your words will be on the clipboard"))
        await waiting.value
        guard !Task.isCancelled, let inTime, NSPasteboard.general.changeCount == copied else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clip.text(timeline, notes: inTime), forType: .string)
        if state == .idle { report(inTime, "Copied with your words") }
    }

    private func report(_ notes: Clip.Notes, _ words: String) {
        if case .failed = notes.speechState { hud.show(.error("Copied without your words. \(notes.speechError ?? "")")) }
        else { hud.show(.toast(words)) }
    }

    /// Finds out what was clicked and said, and saves it.
    private func complete(_ clip: Clip, track: Int?, timeline: Clip.Timeline, notes: Clip.Notes,
                          unnamed: [Int: UnnamedClick]) async -> Clip.Notes {
        let known = notes.clicks, began = ContinuousClock.now
        var notes = notes
        async let clicks = name(unnamed, of: clip, timeline: timeline, in: known)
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
        notes.clicks = await clicks
        log.info("Screen clip complete after \(began.duration(to: .now).secondsValue, privacy: .public) s, speech \(notes.speechState.rawValue, privacy: .public)")
        do { try clip.save(notes) } catch {
            log.error("Clip notes failed: \(error.localizedDescription, privacy: .public)")
        }
        return notes
    }

    /// Reads the text around each click from the video, at the place the recorder noted.
    private func name(_ unnamed: [Int: UnnamedClick], of clip: Clip, timeline: Clip.Timeline,
                      in clicks: [Clip.Notes.Click]) async -> [Clip.Notes.Click] {
        var clicks = clicks
        await withTaskGroup(of: (Int, ClickText?).self) { group in
            for index in unnamed.keys {
                let at = clicks[index].at
                guard let place = (timeline.clicks ?? []).min(by: { abs($0.at - at) < abs($1.at - at) }),
                      abs(place.at - at) < 0.1 else { continue }
                let scale = timeline.scale(at: place.at), video = clip.video
                group.addTask {
                    (index, try? await ClickText.read(video, at: place.at, point: CGPoint(x: place.x, y: place.y), scale: scale))
                }
            }
            for await (index, text) in group {
                guard let text, let what = unnamed[index] else { continue }
                clicks[index] = .init(at: clicks[index].at, on: what.described(by: text), right: clicks[index].right)
            }
        }
        return clicks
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
