import AVFAudio

public enum RecordingError: LocalizedError {
    case unsupportedFormat, conversionFailed, alreadyClosed
    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "The microphone's audio format is unavailable."
        case .conversionFailed: "The recording could not be converted."
        case .alreadyClosed: "The recording has already stopped."
        }
    }
}

/// Receives serialized PCM buffers from the capture adapter or an offline source.
public final class AudioFileWriter {
    public struct Progress: Sendable {
        public let duration: Double
        /// A new normalized RMS level about ten times per second.
        public var level: Double? { meter?.level }
        public let meter: SpeechMeter?
        public let reachedLimit: Bool
    }

    private let url: URL
    private var file: AVAudioFile?
    /// An untrimmed copy for developer capture. Its failures never affect the recording.
    private var original: AVAudioFile?
    private var trimmer: SilenceTrimmer?
    private var converter: AVAudioConverter?
    private let outputFormat: AVAudioFormat
    /// Frames out of the converter, before silence trimming.
    private var convertedFrames = 0
    private var capturedSeconds = 0.0
    private var capturedFrames: Int { min(limit, Int((capturedSeconds * outputFormat.sampleRate).rounded())) }
    private var nextMeterFrame = 0
    private let limit: Int

    /// `trimSilence` shortens long pauses in `url`. `originalURL` also receives the untrimmed audio.
    public init(url: URL, trimSilence: Bool = true, originalURL: URL? = nil, audioOnly: Bool = false) throws {
        // Leave room for AAC priming and packet padding at the 20-minute boundary.
        limit = (audioOnly ? 1199 : 600) * 16_000
        self.url = url
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        self.file = file
        self.outputFormat = file.processingFormat
        if trimSilence && !audioOnly { trimmer = SilenceTrimmer(sampleRate: outputFormat.sampleRate) }
        if let originalURL { original = try? AVAudioFile(forWriting: originalURL, settings: settings) }
    }

    public func append(_ input: AVAudioPCMBuffer) throws -> Progress {
        guard file != nil else { throw RecordingError.alreadyClosed }
        if input.frameLength > 0, capturedFrames < limit {
            if converter?.inputFormat != input.format {
                try drainConverter()
                converter = AVAudioConverter(from: input.format, to: outputFormat)
                converter?.primeMethod = .none
            }
            guard let converter else { throw RecordingError.unsupportedFormat }
            capturedSeconds += Double(input.frameLength) / input.format.sampleRate
            let capacity = ceil(Double(input.frameLength) * outputFormat.sampleRate / input.format.sampleRate) + 32
            guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(capacity))
            else { throw RecordingError.conversionFailed }
            // AVAudioConverter calls its pull block synchronously during this convert call.
            nonisolated(unsafe) var pending: AVAudioPCMBuffer? = input
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, status in
                status.pointee = pending == nil ? .noDataNow : .haveData
                defer { pending = nil }
                return pending
            }
            guard status != .error else { throw error ?? RecordingError.conversionFailed }
            try write(converted)
            if convertedFrames >= nextMeterFrame, let samples = converted.floatChannelData?[0], converted.frameLength > 0 {
                let count = Int(converted.frameLength)
                nextMeterFrame = convertedFrames + 1_600
                return progress(meter: SpeechMeter.measure(UnsafeBufferPointer(start: samples, count: count)))
            }
        }
        return progress(meter: nil)
    }

    private func progress(meter: SpeechMeter?) -> Progress {
        Progress(duration: Double(capturedFrames) / outputFormat.sampleRate,
                 meter: meter, reachedLimit: capturedFrames == limit)
    }

    private func write(_ converted: AVAudioPCMBuffer) throws {
        converted.frameLength = min(converted.frameLength, AVAudioFrameCount(capturedFrames - convertedFrames))
        guard converted.frameLength > 0 else { return }
        convertedFrames += Int(converted.frameLength)
        if original != nil {
            do { try original?.write(from: converted) } catch { original = nil }
        }
        guard let samples = converted.floatChannelData?[0] else { return try file?.write(from: converted) ?? () }
        switch trimmer?.route(UnsafeBufferPointer(start: samples, count: Int(converted.frameLength))) ?? .keep {
        case .keep: try file?.write(from: converted)
        case .hold: break
        case .resume(let held):
            guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(held.count)),
                  let target = buffer.floatChannelData?[0] else { throw RecordingError.conversionFailed }
            held.withUnsafeBufferPointer { target.update(from: $0.baseAddress!, count: held.count) }
            buffer.frameLength = AVAudioFrameCount(held.count)
            try file?.write(from: buffer)
            try file?.write(from: converted)
        }
    }

    private func drainConverter() throws {
        guard let converter else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096)
        else { throw RecordingError.conversionFailed }
        while convertedFrames < capturedFrames {
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { _, status in
                status.pointee = .endOfStream
                return nil
            }
            guard status != .error else { throw error ?? RecordingError.conversionFailed }
            guard buffer.frameLength > 0 else { break }
            try write(buffer)
        }
    }

    public func finish() throws -> RecordedAudio {
        defer { file = nil; original = nil } // Finalize AAC packets and the M4A containers.
        try drainConverter()
        trimmer?.finish()
        return RecordedAudio(file: url, duration: progress(meter: nil).duration,
                             trimmedSeconds: trimmer?.trimmedSeconds ?? 0, originalFile: original?.url)
    }
}
