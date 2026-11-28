import Foundation

/// The colors of the recording indicator for one recording: a two-color gradient for the circle
/// and a nearby shade for the waveform ring around it.
public struct RecordingPalette: Equatable, Sendable {
    public struct Shade: Equatable, Sendable {
        /// Degrees around the color wheel, 0 up to 360.
        public let hue: Double
        public let saturation: Double
        public let brightness: Double
    }

    /// Hue of the gradient's light end, in degrees.
    public let hue: Double
    /// Degrees from the light end to the deep end of the gradient.
    public let shift: Double

    public init(hue: Double, shift: Double) {
        self.hue = Self.wrap(hue)
        self.shift = shift
    }

    public var start: Shade { Shade(hue: hue, saturation: 0.60, brightness: 1) }
    public var end: Shade { Shade(hue: Self.wrap(hue + shift), saturation: 0.88, brightness: 0.92) }

    /// The ring sits between the gradient's two hues, in a lighter shade than the circle.
    public var ring: Shade { Shade(hue: Self.wrap(hue + shift / 2), saturation: 0.62, brightness: 0.97) }

    /// Yellows and yellow-greens turn muddy as a gradient and are hard to see over a light window.
    static let avoidedHues = 48.0...128.0

    /// A random palette whose hue is clearly different from the previous recording's.
    public static func random(avoiding previous: RecordingPalette? = nil) -> RecordingPalette {
        var generator = SystemRandomNumberGenerator()
        return random(avoiding: previous, using: &generator)
    }

    static func random(avoiding previous: RecordingPalette?,
                       using generator: inout some RandomNumberGenerator) -> RecordingPalette {
        var palette = pick(using: &generator)
        for _ in 0..<16 {
            guard let previous, distance(palette.hue, previous.hue) < 50 else { break }
            palette = pick(using: &generator)
        }
        return palette
    }

    private static func pick(using generator: inout some RandomNumberGenerator) -> RecordingPalette {
        let allowed = 360 - (avoidedHues.upperBound - avoidedHues.lowerBound)
        let hue = wrap(avoidedHues.upperBound + Double.random(in: 0..<allowed, using: &generator))
        let size = Double.random(in: 45...70, using: &generator)
        let shift = Bool.random(using: &generator) ? size : -size
        // Lean the gradient away from the avoided hues when it would end inside them.
        return RecordingPalette(hue: hue, shift: avoidedHues.contains(wrap(hue + shift)) ? -shift : shift)
    }

    static func distance(_ a: Double, _ b: Double) -> Double {
        let gap = abs(wrap(a) - wrap(b))
        return min(gap, 360 - gap)
    }

    private static func wrap(_ hue: Double) -> Double {
        let wrapped = hue.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }
}
