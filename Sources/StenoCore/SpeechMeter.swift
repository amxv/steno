import Foundation

public struct SpeechMeter: Equatable, Sendable {
    public static let quiet = SpeechMeter(level: 0, bands: Array(repeating: 0, count: filters.count))
    /// Loudness of the latest audio, 0 at -60 dB and 1 at full scale.
    public let level: Double
    /// Strength of each frequency band from low to high, 0 in silence and 1 for the loudest band of loud speech.
    public let bands: [Double]

    // Narrow constant-Q bandpass filters over the recorder's 16 kHz mono PCM, spaced evenly in pitch.
    private static let filters = (0..<16).map { index in
        let hz = 110 * pow(5_200.0 / 110, Double(index) / 15)
        let omega = 2 * Double.pi * hz / 16_000
        let alpha = sin(omega) / (2 * 3)
        // Speech is much stronger in its low bands. Weighting the high bands up lets each
        // part of the ring lead in turn, instead of the low end always standing tallest.
        return (gain: alpha / (1 + alpha), a1: 2 * cos(omega) / (1 + alpha), a2: (1 - alpha) / (1 + alpha),
                weight: pow(max(hz, 400) / 400, 0.55))
    }

    static func measure(_ samples: UnsafeBufferPointer<Float>) -> Self {
        guard !samples.isEmpty else { return .quiet }
        let window = samples.suffix(512)
        let power = window.reduce(0.0) { $0 + Double($1) * Double($1) }
        let db = 10 * log10(max(power / Double(window.count), 1e-10))
        let level = min(1, max(0, (db + 60) / 60))
        // Room noise sits below 0.18 and stays flat. Speech into a laptop microphone peaks near 0.62.
        let loudness = min(1, max(0, (level - 0.18) / 0.44))
        guard loudness > 0 else { return Self(level: level, bands: quiet.bands) }

        let strengths = filters.map { filter in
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
            return sqrt(bandPower / power) * filter.weight
        }
        // The strongest band shows the full loudness. Raising the others' share of it to a power makes
        // the difference between bands easy to see.
        let strongest = max(strengths.max() ?? 0, 1e-6)
        return Self(level: level, bands: strengths.map { strength in
            let share = strength / strongest
            return loudness * (0.22 + 0.78 * pow(share, 1.3))
        })
    }
}
