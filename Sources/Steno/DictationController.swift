import AppKit
import AVFoundation
import OSLog
import StenoCore

final class DictationController {
    private let model: AppModel
    private let hud = HUDController()
    private let directory = URL.temporaryDirectory.appending(path: "steno-recordings", directoryHint: .isDirectory)
    private let log = Logger(subsystem: "com.amxv.steno", category: "dictation")
    private(set) var session = DictationSession()
    private var generation = UUID()
    private var toggleTime: UInt64 = 0
    private var task: Task<Void, Never>?
    private var recorder: AudioRecorder?
    private var currentFile: URL?
    private let probe = RecordingProbe()
    private var pipeline: TranscriptionPipeline?
    private var keyRejected = false
    private var timing: DictationTiming?
    private var rawTranscript = ""
    private var durationSeconds = 0.0
    private var target = CleanupTarget(name: "the active app", style: .plain)
    var onStateChange: (() -> Void)?
    var onMissingKey: (() -> Void)?
    var onDelivery: ((HistoryEntry) -> Void)?

    init(model: AppModel) throws {
        self.model = model
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for stale in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try fm.removeItem(at: stale)
        }
    }

    func toggle() {
        if session.state == .idle { toggleTime = mach_absolute_time() }
        send(.toggle)
    }

    func cancel() { send(.cancel) }

    func retry() {
        guard session.state == .idle, session.recordingForRetry != nil else { return }
        timing = DictationTiming()
        send(.retry)
    }

    func quit() {
        cancel()
        removeCurrentFile()
    }

    private func removeCurrentFile() {
        if let currentFile, FileManager.default.fileExists(atPath: currentFile.path) {
            do { try FileManager.default.removeItem(at: currentFile) }
            catch { log.error("Unable to remove temporary recording") }
        }
        currentFile = nil
    }

    private func send(_ event: DictationSession.Event) {
        let previous = session.state
        if case .failure = event { timing?.delivery = "failed" }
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
        case .transcribe(let audio):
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
                    removeCurrentFile()
                    send(.transcribed(model.correct(result.reply.text), cleanupEnabled: model.settings.cleanup.enabled))
                } catch {
                    guard generation == token else { return }
                    send(.failure(error.localizedDescription))
                }
            }
        case .clean(let text):
            hud.show(.working("Cleaning up"))
            let token = generation
            timing?.cleanupStart = .now
            timing?.cleanup = "cancelled"
            task = Task {
                do {
                    let reply = try await model.clean(text, target: target)
                    guard generation == token else { return }
                    timing?.cleanupStart = nil
                    timing?.cleanupSeconds = reply.seconds
                    timing?.cleanup = reply.result.outcome.rawValue
                    send(.cleaned(reply.result.text, skipped: reply.result.skippedReason != nil))
                } catch {
                    guard generation == token else { return }
                    timing?.cleanup = "failed"
                    send(.cleaned(text, skipped: true))
                }
            }
        case .deliver(let text):
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(text, forType: .string) else {
                log.error("Delivery failed to write the clipboard, pastePosted=false")
                send(.failure("Could not write to the clipboard."))
                return
            }
            let token = generation
            task = Task {
                let focus = await FocusInspector.inspect()
                guard token == generation else { return }
                var posted = false
                if focus.accessible, focus.facts.verdict != .notEditable, AXIsProcessTrusted(),
                   let events = PasteShortcut.events() {
                    events.down.post(tap: .cghidEventTap)
                    events.up.post(tap: .cghidEventTap)
                    posted = true
                }
                log.info("Delivery \(focus.description, privacy: .public) pastePosted=\(posted, privacy: .public)")
                timing?.delivery = posted ? "paste_posted" : "clipboard"
                let entry = HistoryEntry(text: text, rawText: rawTranscript, appName: target.name,
                                         durationSeconds: durationSeconds)
                send(.delivered(pastePosted: posted))
                onDelivery?(entry)
            }
        case .reset:
            generation = UUID()
            task?.cancel()
            task = nil
            probe.cancel()
            pipeline = nil
            keyRejected = false
            rawTranscript = ""
            durationSeconds = 0
            if let audio = try? recorder?.stop() { timing?.measure(audio) }
            recorder = nil
            timing?.write(to: log)
            timing = nil
            if currentFile != session.recordingForRetry?.file { removeCurrentFile() }
            hud.hide()
        case .toast(let message): hud.show(.toast(message))
        case .error(let message): hud.show(.error(message))
        case .pulse: hud.pulse()
        }
    }

    private func prepare(token: UUID) async {
        do {
            let id = model.settings.transcription.providerID
            _ = try model.settings.provider(id: id)
            let key = try await model.secrets.key(for: id)
            guard token == generation else { return }
            guard key != nil else {
                send(.failure(KeyError.missing.localizedDescription))
                onMissingKey?()
                return
            }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
            default: allowed = false
            }
            guard token == generation else { return }
            guard allowed else {
                send(.failure("Microphone access is off. Open Microphone Settings from the steno menu."))
                return
            }
            send(.ready)
        } catch {
            guard token == generation else { return }
            send(.failure(error.localizedDescription))
        }
    }

    private func startRecorder() {
        let file = directory.appending(path: "\(UUID().uuidString).m4a")
        let token = generation
        currentFile = file
        let recorder = AudioRecorder()
        self.recorder = recorder
        do {
            try recorder.start(file: file, toggleTime: toggleTime) { [weak self] event in
                Task { @MainActor in
                    guard let self, self.generation == token, self.session.state == .recording else { return }
                    switch event {
                    case let .progress(meter, elapsed):
                        self.hud.show(.recording(meter: meter, elapsed: elapsed, keyRejected: self.keyRejected))
                    case .limitReached: self.send(.limitReached)
                    case .deviceChanged:
                        self.log.info("Input device changed; finishing captured audio")
                        self.send(.deviceChanged)
                    case let .failure(message): self.send(.failure(message))
                    }
                }
            }
            hud.show(.recording(meter: .quiet, elapsed: 0))
            let pipeline = model.transcriptionPipeline
            self.pipeline = pipeline
            probe.begin(pipeline) { [weak self] in
                guard let self, token == generation, session.state == .recording else { return }
                keyRejected = true
                hud.show(.error("Transcription key rejected. Recording continues."))
            }
        } catch { send(.failure(error.localizedDescription)) }
    }
}
