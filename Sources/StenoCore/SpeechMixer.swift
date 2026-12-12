import Foundation

/// Independent level tracking keeps loud playback from turning down a quiet mic.
/// Gains are applied only to the recording, never to the user's output device.
struct SpeechMixer {
    private struct Level {
        var envelope: Float = 0
        var gain: Float = 1

        mutating func update(_ samples: UnsafePointer<Float>, count: Int, seconds: Float) -> Float {
            var power: Float = 0
            for i in 0..<count { power += samples[i] * samples[i] }
            let rms = sqrt(power / Float(count))
            // Track a new loud voice quickly but ride through short speech pauses.
            envelope = max(rms, envelope * exp(-seconds / 0.20))
            let target: Float
            if rms < 0.004 {
                // Avoid turning room tone and codec noise into speech.
                target = min(1, gain)
            } else {
                target = min(4, 0.115 / envelope)
            }
            let time: Float = target < gain ? 0.012 : 0.12
            let previous = gain
            gain += (target - gain) * (1 - exp(-seconds / time))
            return (gain - previous) / Float(count)
        }
    }

    private var microphone = Level()
    private var playback = Level()
    private var limiter: Float = 1

    /// Overwrite the mic with the mix. Short windows also handle large HAL buffers.
    mutating func mix(mic: UnsafeMutablePointer<Float>, system: UnsafePointer<Float>, count: Int, rate: Double) {
        let window = max(1, Int(rate / 100))
        let release = Float(1 - exp(-1 / (rate * 0.08)))
        for offset in stride(from: 0, to: count, by: window) {
            let n = min(count - offset, window)
            let seconds = Float(Double(n) / rate)
            var a = microphone.gain
            var b = playback.gain
            let da = microphone.update(mic + offset, count: n, seconds: seconds)
            let db = playback.update(system + offset, count: n, seconds: seconds)
            for i in offset..<(offset + n) {
                a += da
                b += db
                let sum = mic[i] * a + system[i] * b
                // Catch a sudden overlap immediately and release smoothly.
                limiter += (1 - limiter) * release
                if abs(sum) * limiter > 0.92 { limiter = 0.92 / abs(sum) }
                mic[i] = sum * limiter
            }
        }
    }
}
