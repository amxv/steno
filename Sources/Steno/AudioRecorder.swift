import AVFoundation
import AudioToolbox
import CoreAudio
import OSLog
import StenoCore

nonisolated private let audioLog = Logger(subsystem: "com.amxv.steno", category: "recorder")

nonisolated enum CaptureEvent: Sendable {
    case progress(meter: SpeechMeter, elapsed: Double)
    case limitReached, deviceChanged
    case failure(String)
}

/// The tap callback may overlap shutdown. Close the encoder only after the last write.
nonisolated private final class CaptureSink: @unchecked Sendable {
    private let lock = NSLock()
    private let writer: AudioFileWriter
    private var accepting = true
    private var firstBuffer = true
    private let toggleTime: UInt64
    private let emit: @Sendable (CaptureEvent) -> Void

    init(writer: AudioFileWriter, toggleTime: UInt64, emit: @escaping @Sendable (CaptureEvent) -> Void) {
        self.writer = writer
        self.toggleTime = toggleTime
        self.emit = emit
    }

    func receive(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        lock.withLock {
            guard accepting else { return }
            if firstBuffer {
                firstBuffer = false
                let now = time.isHostTimeValid ? time.hostTime : mach_absolute_time()
                let ms = AVAudioTime.seconds(forHostTime: now - min(now, toggleTime)) * 1_000
                audioLog.info("First audio captured \(ms, privacy: .public) ms after toggle")
            }
            do {
                let progress = try writer.append(buffer)
                if let meter = progress.meter { emit(.progress(meter: meter, elapsed: progress.duration)) }
                if progress.reachedLimit {
                    accepting = false
                    emit(.limitReached)
                }
            } catch {
                accepting = false
                emit(.failure(error.localizedDescription))
            }
        }
    }

    func finish() throws -> RecordedAudio {
        try lock.withLock {
            accepting = false
            return try writer.finish()
        }
    }
}

final class AudioRecorder {
    /// Load the HAL plug-in without initializing an audio unit or starting device I/O.
    @concurrent static func preloadAudioComponent() async {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        var unit: AudioComponentInstance?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &unit) == noErr, let unit else { return }
        AudioComponentInstanceDispose(unit)
    }

    private lazy var engine = AVAudioEngine()
    private let outputMute = RecordingOutputMute()
    private var sink: CaptureSink?
    private var systemAudio: SystemAudioCapture?
    private var testMicrophone: TestMicrophone?
    private var installedTap = false
    private var configurationObserver: NSObjectProtocol?
    private var inputListener: AudioObjectPropertyListenerBlock?
    private var inputAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                          mScope: kAudioObjectPropertyScopeGlobal,
                                                          mElement: kAudioObjectPropertyElementMain)

    func start(file: URL, originalFile: URL? = nil, audioOnly: Bool, includeSystemAudio: Bool,
               toggleTime: UInt64, emit: @escaping @Sendable (CaptureEvent) -> Void) throws {
        let writer = try AudioFileWriter(url: file, originalURL: originalFile, audioOnly: audioOnly)
        let sink = CaptureSink(writer: writer, toggleTime: toggleTime, emit: emit)
        self.sink = sink
        guard !Places.current.isTestCopy else {
            testMicrophone = try TestMicrophone(file: TranscriptionPipeline.testClip()) { sink.receive($0, at: $1) }
            return
        }
        let listener: AudioObjectPropertyListenerBlock = { @Sendable _, _ in emit(.deviceChanged) }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &inputAddress, .main, listener) == noErr {
            inputListener = listener
        }
        do {
            if includeSystemAudio {
                let capture = SystemAudioCapture()
                systemAudio = capture
                try capture.start(receive: { sink.receive($0, at: $1) }, emit: emit)
            } else {
                let input = engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else { throw RecordingError.unsupportedFormat }
                input.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable buffer, time in
                    sink.receive(buffer, at: time)
                }
                installedTap = true
                configurationObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
                ) { @Sendable _ in emit(.deviceChanged) }
                outputMute.start()
                try engine.start()
            }
            audioLog.info("Recorder started")
        } catch {
            _ = try? stop()
            if includeSystemAudio {
                audioLog.error("System audio unavailable: \(error.localizedDescription, privacy: .public)")
                throw SystemAudioCapture.Unavailable()
            }
            throw error
        }
    }

    func stop() throws -> RecordedAudio? {
        testMicrophone?.stop()
        testMicrophone = nil
        if let inputListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &inputAddress, .main, inputListener)
            self.inputListener = nil
        }
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }
        systemAudio?.stop()
        systemAudio = nil
        if installedTap {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            installedTap = false
        }
        outputMute.stop()
        defer { sink = nil }
        guard let recording = try sink?.finish() else { return nil }
        let bytes = (try? recording.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        audioLog.info("Recorder stopped, \(recording.duration, privacy: .public) seconds, \(recording.trimmedSeconds, privacy: .public) seconds of pauses trimmed, \(bytes, privacy: .public) bytes")
        return recording
    }
}
