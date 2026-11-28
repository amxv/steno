import Foundation

public struct SpeechMeter: Equatable, Sendable {
    public static let quiet = SpeechMeter(level: 0, barHeights: Array(repeating: 2.8, count: filters.count))
    public let level: Double
    public let barHeights: [Double]

    // Constant-Q bandpass filters over the recorder's 16 kHz mono PCM.
    private static let filters = [125, 180, 260, 375, 540, 780, 1120, 1610, 2320, 3340, 4800].map { hz in
        let omega = 2 * Double.pi * Double(hz) / 16_000
        let alpha = sin(omega) / (2 * 1.4)
        return (gain: alpha / (1 + alpha), a1: 2 * cos(omega) / (1 + alpha), a2: (1 - alpha) / (1 + alpha))
    }

    static func measure(_ samples: UnsafeBufferPointer<Float>) -> Self {
        guard !samples.isEmpty else { return .quiet }
        let window = samples.suffix(512)
        let power = window.reduce(0.0) { $0 + Double($1) * Double($1) }
        let db = 10 * log10(max(power / Double(window.count), 1e-10))
        let level = min(1, max(0, (db + 60) / 60))
        let loudness = max(0, (level - 0.18) / 0.82)
        guard loudness > 0 else { return Self(level: level, barHeights: quiet.barHeights) }

        let heights = filters.enumerated().map { index, filter in
            var previousInput = 0.0, olderInput = 0.0
            var previousOutput = 0.0, olderOutput = 0.0
            var bandPower = 0.0
            for sample in window {
                let input = Double(sample)
                let output = filter.gain * (input - olderInput) + filter.a1 * previousOutput - filter.a2 * olderOutput
                bandPower += output * output
                olderInput = previousInput
                previousInput = input
                olderOutput = previousOutput
                previousOutput = output
            }
            let strength = min(1, sqrt(bandPower / power))
            let position = Double(index) / Double(filters.count - 1)
            let envelope = 0.42 + 0.58 * sin(.pi * position)
            return 2.8 + 19 * envelope * loudness * (0.85 + 0.30 * strength)
        }
        return Self(level: level, barHeights: heights)
    }
}
