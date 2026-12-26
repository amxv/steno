import AVFAudio
import Foundation
import StenoCore

/// Turns the microphone track of a clip into phrases with times, using the dictation providers.
enum ClipTranscriber {
    private static let together = 16

    static func transcribe(_ video: URL, track: Int, pipeline: TranscriptionPipeline, probe: RecordingProbe) async throws -> [Clip.Notes.Phrase] {
        let samples = try await ClipAudio.samples(of: video, track: track)
        let ranges = SpeechSplitter.phrases(samples, rate: ClipAudio.rate)
        let folder = Places.current.temporary.appending(path: "steno-clip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = probe.outcome
        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var found = [Int: String]()
            for (index, range) in ranges.enumerated() {
                if index >= together, let (done, text) = try await group.next() { found[done] = text }
                group.addTask {
                    let file = folder.appending(path: "\(index).m4a")
                    try await ClipAudio.write(samples[range], to: file)
                    return (index, try await pipeline.transcribe(file: file, probe: outcome).reply.text)
                }
            }
            for try await (done, text) in group { found[done] = text }
            return ranges.indices.compactMap { index in
                guard let text = found[index], !text.isEmpty else { return nil }
                return .init(at: Double(ranges[index].lowerBound) / ClipAudio.rate, text: text)
            }
        }
    }
}
