import AVFAudio
import CoreAudio
import Synchronization

/// Core Audio supplies the microphone streams first, then the mono process tap.
/// The aggregate device clocks them together. Keep encoding off its I/O thread.
public final class MixedAudioInput: @unchecked Sendable {
    public typealias Receiver = @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void
    private let receive: Receiver
    private let failed: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.amxv.steno.mix", qos: .userInitiated)
    private let signal: DispatchSourceUserDataAdd
    private let slots: [Slot]
    private let micStreams: Int
    private var mixer = SpeechMixer() // accessed only on queue
    private let produced = Atomic<Int>(0)
    private let consumed = Atomic<Int>(0)
    private let invalid = Atomic(false)

    private final class Slot {
        let buffer: AVAudioPCMBuffer
        let system: AVAudioPCMBuffer
        var hostTime: UInt64 = 0
        init(format: AVAudioFormat, capacity: AVAudioFrameCount) throws {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
                  let system = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
                throw RecordingError.conversionFailed
            }
            self.buffer = buffer
            self.system = system
        }
    }

    public init(rate: Double, micStreams: Int, capacity: AVAudioFrameCount,
                receive: @escaping Receiver, failed: @escaping @Sendable () -> Void) throws {
        guard micStreams > 0, rate > 0, capacity > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
        else { throw RecordingError.unsupportedFormat }
        self.micStreams = micStreams
        self.receive = receive
        self.failed = failed
        slots = try (0..<64).map { _ in try Slot(format: format, capacity: capacity) }
        signal = DispatchSource.makeUserDataAddSource(queue: queue)
        signal.setEventHandler { [weak self] in self?.drain() }
        signal.activate()
    }

    /// Only the HAL callback writes slots. Publish a slot after filling all of it.
    public func push(_ input: UnsafePointer<AudioBufferList>, hostTime: UInt64) {
        guard !invalid.load(ordering: .relaxed) else { return }
        let index = produced.load(ordering: .relaxed)
        let slot = slots[index % slots.count]
        guard index - consumed.load(ordering: .acquiring) < slots.count,
              copyInputs(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)), into: slot)
        else {
            invalid.store(true, ordering: .releasing)
            signal.add(data: 1)
            return
        }
        slot.hostTime = hostTime
        produced.store(index + 1, ordering: .releasing)
        signal.add(data: 1)
    }

    private func copyInputs(_ inputs: UnsafeMutableAudioBufferListPointer, into slot: Slot) -> Bool {
        let output = slot.buffer
        guard inputs.count == micStreams + 1, let samples = output.floatChannelData?[0] else { return false }
        let tap = inputs[micStreams]
        let frames = Int(tap.mDataByteSize) / MemoryLayout<Float>.stride
        guard tap.mNumberChannels == 1, frames > 0, frames <= output.frameCapacity,
              let system = tap.mData?.assumingMemoryBound(to: Float.self) else { return false }
        output.frameLength = AVAudioFrameCount(frames)
        var channels = 0
        for i in 0..<micStreams { channels += Int(inputs[i].mNumberChannels) }
        guard channels > 0 else { return false }
        samples.update(repeating: 0, count: frames)
        for i in 0..<micStreams {
            let stream = inputs[i]
            let width = Int(stream.mNumberChannels)
            guard width > 0, stream.mDataByteSize == frames * width * MemoryLayout<Float>.stride,
                  let mic = stream.mData?.assumingMemoryBound(to: Float.self) else { return false }
            for frame in 0..<frames {
                for channel in 0..<width { samples[frame] += mic[frame * width + channel] }
            }
        }
        if channels > 1 {
            for frame in 0..<frames { samples[frame] /= Float(channels) }
        }
        slot.system.frameLength = output.frameLength
        slot.system.floatChannelData![0].update(from: system, count: frames)
        return true
    }

    private func drain() {
        var index = consumed.load(ordering: .relaxed)
        while index < produced.load(ordering: .acquiring) {
            let slot = slots[index % slots.count]
            mixer.mix(mic: slot.buffer.floatChannelData![0], system: slot.system.floatChannelData![0],
                      count: Int(slot.buffer.frameLength), rate: slot.buffer.format.sampleRate)
            receive(slot.buffer, AVAudioTime(hostTime: slot.hostTime))
            index += 1
            consumed.store(index, ordering: .releasing)
        }
        if invalid.exchange(false, ordering: .acquiringAndReleasing) { failed() }
    }

    /// Call only after stopping the I/O callback, before closing the encoder.
    public func finish() {
        signal.cancel()
        queue.sync { drain() }
    }
}
