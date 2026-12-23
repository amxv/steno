import AVFoundation

/// Reads one audio track of a clip and writes parts of it for transcription.
public enum ClipAudio {
    public static let rate = 16_000.0

    public enum Failure: LocalizedError {
        case unreadable
        public var errorDescription: String? { "The clip's microphone track cannot be read." }
    }

    /// The whole track as mono samples. Sample 0 is second 0 of the video, also if the track starts later.
    @concurrent public static func samples(of video: URL, track index: Int) async throws -> [Float] {
        let asset = AVURLAsset(url: video)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard tracks.indices.contains(index) else { throw Failure.unreadable }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[index], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buffer.dataBuffer else { continue }
            let place = Int((buffer.presentationTimeStamp.seconds * rate).rounded())
            if place > samples.count { samples.append(contentsOf: repeatElement(0, count: place - samples.count)) }
            let count = block.dataLength / MemoryLayout<Float>.stride
            let part = try [Float](unsafeUninitializedCapacity: count) { target, used in
                try block.copyDataBytes(to: UnsafeMutableRawBufferPointer(target))
                used = count
            }
            samples.append(contentsOf: part)
        }
        guard reader.status == .completed else { throw reader.error ?? Failure.unreadable }
        return samples
    }

    @concurrent public static func write(_ samples: ArraySlice<Float>, to file: URL) async throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw Failure.unreadable }
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let audio = try AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000
        ])
        try audio.write(from: buffer)
        audio.close()
    }
}
