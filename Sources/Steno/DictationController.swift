import AppKit
import AVFoundation
import OSLog
import StenoCore

final class DictationController {
    private let model: AppModel
    private let hud = HUDController()
    private let folder: RecordingFolder
    private var directory: URL { folder.url }
    private let log = Logger(subsystem: "com.amxv.steno", category: "dictation")
    private(set) var session = DictationSession()
    /// The recording a `steno record` command started, if any.
    private let control = RecordingControl()
    private var generation = UUID()
    private var toggleTime: UInt64 = 0
    private var task: Task<Void, Never>?
    private var recorder: AudioRecorder?
    private var currentFile: URL?
    private var currentOriginal: URL?
    private var capture: DeveloperCaptureDraft?
    private let probe = RecordingProbe()
    private var pipeline: TranscriptionPipeline?
    private var keyRejected = false
    /// The recording indicator's colors, picked afresh for every recording.
    private var palette = RecordingPalette.random()
    private var timing: DictationTiming?
    private var rawTranscript = ""
    private var durationSeconds = 0.0
    private var target = CleanupTarget(name: "the active app", style: .plain)
    /// The window focused when recording started, read while the user speaks.
    /// Cleanup takes it if it is ready, even when the dictation goes to another app:
    /// starting in a window is how the user picks what cleanup sees.
    private var screenContext: ScreenContext?
    private var screenTask: Task<Void, Never>?
    /// The recording being worked on, until `reset`.
    private var heard: RecordedAudio?
    private struct Cancelled {
        let audio: Data
        let duration: TimeInterval
        let trimmedSeconds: TimeInterval
        let target: CleanupTarget
        let screen: ScreenContext?
    }
    private var cancelled = BriefKeep<Cancelled>()
    var canRecover: Bool { session.state == .idle && session.recordingForRetry == nil && cancelled.holds() }
    /// Nothing is recorded, worked on, kept for Retry or Recover, or shown.
    var isIdle: Bool { session.state == .idle && session.recordingForRetry == nil && !cancelled.holds() && !hud.showsMessage }
    var onStateChange: (() -> Void)?
    var onMissingKey: (() -> Void)?
    var onDelivery: ((HistoryEntry) -> Void)?

    init(model: AppModel) throws {
        self.model = model
        folder = try RecordingFolder()
    }

    func toggle(audioOnly: Bool = false) {
        if session.state == .idle { toggleTime = mach_absolute_time() }
        send(audioOnly ? .toggleAudio : .toggle)
    }

    func cancel() { send(.cancel) }

    /// A `steno record` command from `RecordingServer`. Its recordings save without touching the clipboard.
    func handle(_ command: RecordingCommand, reply: @escaping RecordingControl.Reply) {
        control.handle(command, session: session, includeSystemAudio: model.settings.includeSystemAudio,
                       toggle: { toggle(audioOnly: true) }, cancel: { cancel() }, reply: reply)
    }

    func retry() {
        guard session.state == .idle, session.recordingForRetry != nil else { return }
        timing = DictationTiming()
        send(.retry)
    }

    /// Sends the dictation that was just cancelled through the usual steps, to the clipboard.
    func recover() {
        guard session.state == .idle, session.recordingForRetry == nil else { return }
        guard let kept = cancelled.take() else {
            onStateChange?()
            return
        }
        let file = directory.appending(path: "\(UUID().uuidString).m4a")
        do { try kept.audio.write(to: file) } catch {
            cancelled.keep(kept)
            forgetCancelledLater()
            hud.show(.error("Could not recover the dictation. \(error.localizedDescription)"))
            return
        }
        currentFile = file
        target = kept.target
        screenContext = kept.screen
        timing = DictationTiming()
        send(.recover(RecordedAudio(file: file, duration: kept.duration, trimmedSeconds: kept.trimmedSeconds)))
    }

    /// Moves what was recorded into memory, before `reset` deletes the file.
    private func keepCancelled() {
        if let recorder {
            let app = NSWorkspace.shared.frontmostApplication
            target = CleanupTarget(name: app?.localizedName ?? "the active app", style: FormattingStyle(bundleID: app?.bundleIdentifier))
            heard = try? recorder.stop()
            if let heard { timing?.measure(heard) }
            self.recorder = nil
        }
        // One that is too short to transcribe doesn't replace a longer one.
        guard let heard, heard.duration >= DictationSession.shortest else { return }
        do {
            cancelled.keep(Cancelled(audio: try Data(contentsOf: heard.file), duration: heard.duration,
                                     trimmedSeconds: heard.trimmedSeconds, target: target, screen: screenContext))
            forgetCancelledLater()
        } catch { log.error("Cancelled dictation was not kept: \(error.localizedDescription, privacy: .public)") }
    }

    private func forgetCancelledLater() {
        onStateChange?()
        let window = cancelled.window
        Task { [weak self] in
            try? await Task.sleep(for: window)
            // A later cancel has its own window, and its own task.
            guard let self, cancelled.expire() else { return }
            onStateChange?()
        }
    }

    func warn(_ message: String) { hud.show(.error(message)) }

    /// Makes room for the pill of a screen recording.
    func clearMessage() { hud.clearMessage() }

    func quit() {
        cancel()
        cancelled.clear()
        removeCurrentFile()
    }

    private func removeCurrentFile() {
        for file in [currentFile, currentOriginal].compactMap(\.self) where FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) }
            catch { log.error("Unable to remove temporary recording") }
        }
        currentFile = nil
        currentOriginal = nil
    }

    private func send(_ event: DictationSession.Event) {
        let previous = session.state
        if case .failure(let message, _) = event {
            timing?.delivery = "failed"
            control.failed(message)
        }
        let effects = session.handle(event)
        if previous != session.state {
            log.info("Session \(previous.rawValue, privacy: .public) -> \(self.session.state.rawValue, privacy: .public)")
            onStateChange?()
        }
        for effect in effects { perform(effect) }
    }

    private func perform(_ effect: DictationSession.Effect) {
        switch effect {
        case .prepare:
            generation = UUID()
            let token = generation
            task = Task { await prepare(token: token) }
        case .startRecording:
            removeCurrentFile()
            timing = DictationTiming()
            startRecorder()
            if session.state == .recording, !session.audioOnly { startScreenContext() }
            if session.state == .recording { control.didStart { [weak self] in self?.toggle(audioOnly: true) } }
        case .stopRecording:
            let app = NSWorkspace.shared.frontmostApplication
            target = CleanupTarget(name: app?.localizedName ?? "the active app", style: FormattingStyle(bundleID: app?.bundleIdentifier))
            do {
                guard let audio = try recorder?.stop() else { throw RecordingError.alreadyClosed }
                recorder = nil
                timing?.measure(audio)
                timing?.delivery = "too_short"
                send(.recordingFinished(audio))
            } catch { send(.failure(error.localizedDescription)) }
        case .save(let audio):
            hud.show(.working("Saving audio"))
            let token = generation
            task = Task {
                do {
                    let file = try await AudioExport.save(audio)
                    guard token == generation else {
                        try? FileManager.default.removeItem(at: file)
                        return
                    }
                    if control.active {
                        control.saved(file, duration: audio.duration)
                        timing?.delivery = "audio_command"
                        send(.saved(copied: nil))
                        return
                    }
                    let copied = Paster.copy(file.path)
                    timing?.delivery = copied ? "audio_path" : "audio_saved"
                    send(.saved(copied: copied))
                } catch {
                    guard generation == token else { return }
                    send(.failure("Could not save audio. \(error.localizedDescription)"))
                }
            }
        case .transcribe(let audio):
            heard = audio
            hud.show(.working("Transcribing"))
            let token = generation
            let outcome = pipeline == nil ? ProbeOutcome.answered : probe.outcome
            let upload = pipeline ?? model.transcriptionPipeline
            timing?.measure(audio)
            timing?.transcriptionStart = .now
            timing?.delivery = "cancelled"
            task = Task {
                do {
                    let result = try await upload.transcribe(file: audio.file, probe: outcome)
                    guard generation == token else { return }
                    timing?.transcriptionStart = nil
                    timing?.transcriptionSeconds = result.seconds
                    timing?.model = result.reply.model.model
                    timing?.cleanup = model.settings.cleanup.enabled ? "not_reached" : "disabled"
                    if result.reply.text.isEmpty { timing?.delivery = "empty_transcript" }
                    rawTranscript = result.reply.text
                    durationSeconds = audio.duration
                    let corrected = model.correct(result.reply.text)
                    if DeveloperCapture.isEnabled() {
                        // The draft takes the files; reset archives them after delivery.
                        capture = DeveloperCaptureDraft(audio: audio, transcription: upload.settings.transcription,
                            reply: result.reply, corrected: corrected, cleanup: model.settings.cleanup,
                            vocabulary: model.vocabulary)
                        currentFile = nil
                        currentOriginal = nil
                    }
                    // Kept until reset, for a cancel during cleanup.
                    send(.transcribed(corrected, cleanupEnabled: model.settings.cleanup.enabled))
                } catch {
                    guard generation == token else { return }
                    if DeveloperCapture.isEnabled() {
                        // Reset archives a copy; the recording stays in place for Retry.
                        capture = DeveloperCaptureDraft(audio: audio, transcription: upload.settings.transcription,
                                                        error: error.localizedDescription, cleanup: model.settings.cleanup)
                    }
                    send(.failure(error.localizedDescription))
                }
            }
        case .clean(let text):
            hud.show(.working("Cleaning up"))
            let token = generation
            timing?.cleanupStart = .now
            timing?.cleanup = "cancelled"
            // Never wait for the capture: a context still being read is left out.
            let screen = screenContext
            capture?.screen = screen
            task = Task {
                do {
                    let reply = try await model.clean(text, target: target, screen: screen)
                    guard generation == token else { return }
                    timing?.cleanupStart = nil
                    timing?.cleanupSeconds = reply.seconds
                    timing?.cleanup = reply.result.outcome.rawValue
                    capture?.cleaned = reply.result
                    capture?.cleanup = reply.config
                    send(.cleaned(reply.result.text, skipped: reply.result.skippedReason != nil))
                } catch {
                    guard generation == token else { return }
                    timing?.cleanup = "failed"
                    capture?.cleanupError = error.localizedDescription
                    send(.cleaned(text, skipped: true))
                }
            }
        case .deliver(let text):
            let token = generation
            task = Task { await deliver(text, token: token) }
        case .copy(let text):
            capture?.delivered = text
            guard Paster.copy(text) else { return send(.failure("Could not write to the clipboard.")) }
            delivered(text, posted: false)
        case .keepCancelled: keepCancelled()
        case .reset:
            control.failed("The recording was cancelled or ended before it was saved.")
            generation = UUID()
            task?.cancel()
            task = nil
            probe.cancel()
            screenTask?.cancel()
            screenTask = nil
            screenContext = nil
            heard = nil
            pipeline = nil
            keyRejected = false
            rawTranscript = ""
            durationSeconds = 0
            if let audio = try? recorder?.stop() { timing?.measure(audio) }
            recorder = nil
            timing?.write(to: log)
            capture?.save(timing: timing, target: target, log: log)
            capture = nil
            timing = nil
            if currentFile != session.recordingForRetry?.file { removeCurrentFile() }
            hud.hide()
        case .toast(let message): hud.show(.toast(message))
        case let .error(message, page): hud.show(.error(message, page))
        case .pulse: hud.pulse()
        }
    }

    private func deliver(_ text: String, token: UUID) async {
        let target = await Paster.find()
        guard token == generation else { return }
        capture?.delivered = text
        guard let posted = Paster.put(text, into: target) else {
            send(.failure("Could not write to the clipboard."))
            return
        }
        log.info("Delivery \(target.focus.description, privacy: .public) pastePosted=\(posted, privacy: .public)")
        delivered(text, posted: posted, blocked: model.reminders.remind(of: .accessibility, granted: target.focus.accessible))
    }

    private func delivered(_ text: String, posted: Bool, blocked: Reminder? = nil) {
        timing?.delivery = posted ? "paste_posted" : "clipboard"
        let entry = HistoryEntry(text: text, rawText: rawTranscript, appName: self.target.name,
                                 durationSeconds: durationSeconds)
        send(.delivered(pastePosted: posted, blocked: blocked))
        onDelivery?(entry)
    }

    private func prepare(token: UUID) async {
        guard RunningFiles.path() != nil else { return send(.failure(Problem.filesDeleted.text)) }
        do {
            if !session.audioOnly {
                let id = model.settings.transcription.providerID
                _ = try model.settings.provider(id: id)
                let key = try await model.secrets.key(for: id)
                guard token == generation else { return }
                guard key != nil else {
                    send(.failure(KeyError.missing.localizedDescription))
                    onMissingKey?()
                    return
                }
            }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case _ where Places.current.isTestCopy: allowed = true
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
            default: allowed = false
            }
            guard token == generation else { return }
            guard allowed else {
                let problem = Problem("Microphone access is off.", missing: .microphone)
                send(.failure(problem.text, problem.page))
                return
            }
            send(.ready)
        } catch {
            guard token == generation else { return }
            send(.failure(error.localizedDescription))
        }
    }

    /// Reads the frontmost window while the user speaks, when cleanup will use it.
    private func startScreenContext() {
        screenTask?.cancel()
        screenContext = nil
        let cleanup = model.settings.cleanup
        guard cleanup.enabled, cleanup.screenContext, !Places.current.isTestCopy else { return }
        let token = generation
        screenTask = Task {
            let context = await ScreenContextCapture.capture()
            guard token == generation, !Task.isCancelled else { return }
            screenContext = context
        }
    }

    private func startRecorder() {
        let name = UUID().uuidString
        let file = directory.appending(path: "\(name).m4a")
        let systemAudio = model.settings.includeSystemAudio
        let original = !session.audioOnly && DeveloperCapture.isEnabled() ? directory.appending(path: "\(name)-original.m4a") : nil
        let token = generation
        currentFile = file
        currentOriginal = original
        let recorder = AudioRecorder()
        self.recorder = recorder
        do {
            try recorder.start(file: file, originalFile: original, audioOnly: session.audioOnly,
                               includeSystemAudio: systemAudio, toggleTime: toggleTime) { [weak self] event in
                Task { @MainActor in
                    guard let self, self.generation == token, self.session.state == .recording else { return }
                    switch event {
                    case let .progress(meter, elapsed):
                        self.hud.show(.recording(meter: meter, elapsed: elapsed, palette: self.palette, keyRejected: self.keyRejected, audioOnly: self.session.audioOnly, systemAudio: systemAudio))
                    case .limitReached: self.send(.limitReached)
                    case .deviceChanged:
                        self.log.info("Input device changed; finishing captured audio")
                        self.send(.deviceChanged)
                    case let .failure(message): self.send(.failure(message))
                    }
                }
            }
            palette = .random(avoiding: palette)
            hud.show(.recording(meter: .quiet, elapsed: 0, palette: palette, audioOnly: session.audioOnly, systemAudio: systemAudio))
            guard !session.audioOnly else { return }
            let pipeline = model.transcriptionPipeline
            self.pipeline = pipeline
            probe.begin(pipeline) { [weak self] in
                guard let self, token == generation, session.state == .recording else { return }
                keyRejected = true
                hud.show(.error("Transcription key rejected. Recording continues."))
            }
        } catch { send(.failure(error.localizedDescription, error is SystemAudioCapture.Unavailable ? .systemAudio : nil)) }
    }
}
