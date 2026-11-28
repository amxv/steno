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
        public let level: Double?
        public let reachedLimit: Bool
    }

    private let url: URL
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private let outputFormat: AVAudioFormat
    private var framesWritten = 0
    private var capturedSeconds = 0.0
    private var capturedFrames: Int { min(limit, Int((capturedSeconds * outputFormat.sampleRate).rounded())) }
    private var nextMeterFrame = 0
    private let limit = 600 * 16_000

    public init(url: URL) throws {
        self.url = url
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        self.file = file
        self.outputFormat = file.processingFormat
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
            if framesWritten >= nextMeterFrame, let samples = converted.floatChannelData?[0], converted.frameLength > 0 {
                let count = Int(converted.frameLength)
                let power = UnsafeBufferPointer(start: samples, count: count).reduce(Float.zero) { $0 + $1 * $1 }
                let db = 10 * log10(max(Double(power) / Double(count), 1e-10))
                nextMeterFrame = framesWritten + 1_600
                return progress(level: min(1, max(0, (db + 60) / 60)))
            }
        }
        return progress(level: nil)
    }

    private func progress(level: Double?) -> Progress {
        Progress(duration: Double(capturedFrames) / outputFormat.sampleRate,
                 level: level, reachedLimit: capturedFrames == limit)
    }

    private func write(_ converted: AVAudioPCMBuffer) throws {
        converted.frameLength = min(converted.frameLength, AVAudioFrameCount(capturedFrames - framesWritten))
        if converted.frameLength > 0 {
            try file?.write(from: converted)
            framesWritten += Int(converted.frameLength)
        }
    }

    private func drainConverter() throws {
        guard let converter else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096)
        else { throw RecordingError.conversionFailed }
        while framesWritten < capturedFrames {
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
        defer { file = nil } // Finalize AAC packets and the M4A container.
        try drainConverter()
        return RecordedAudio(file: url, duration: progress(level: nil).duration)
    }
}
