import AVFAudio
import Foundation

/// What a test copy hears: the bundled test recording, over and over, as fast as a microphone would give
/// it. Opening the real one could lower the sound of the user's headset or disturb their dictation.
nonisolated final class TestMicrophone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.amxv.steno.test-microphone")
    private let timer: any DispatchSourceTimer

    init(file: URL, receive: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void) throws {
        let audio = try AVAudioFile(forReading: file)
        let format = audio.processingFormat
        let frames = AVAudioFrameCount(format.sampleRate / 10)
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        timer.setEventHandler { @Sendable in
            if audio.framePosition >= audio.length { audio.framePosition = 0 }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  (try? audio.read(into: buffer, frameCount: frames)) != nil else { return }
            receive(buffer, AVAudioTime(hostTime: mach_absolute_time()))
        }
        timer.resume()
    }

    func stop() { timer.cancel() }
}
