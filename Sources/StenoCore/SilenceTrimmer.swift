import Foundation

/// Shortens long pauses while the recording is captured, so a speaker who stops
/// to think does not upload dead air. A pause up to `keptLead + keptTail`
/// seconds stays intact. A longer one keeps its first `keptLead` seconds and the
/// `keptTail` seconds just before speech resumes, which preserves soft onsets.
///
/// Silence is judged against an adaptive noise floor and an absolute ceiling, so
/// anything near speech level is always kept. Very noisy rooms are never trimmed.
public struct SilenceTrimmer: Sendable {
    public enum Route: Equatable, Sendable {
        /// Write the buffer.
        case keep
        /// The buffer is held or dropped. Write nothing.
        case hold
        /// Write these held samples, then the buffer.
        case resume([Float])
    }

    public static let keptLead = 1.0
    public static let keptTail = 0.5
    /// Levels at or above this are always speech.
    static let speechCeilingDB = -38.0
    /// Levels within this margin above the noise floor count as silence.
    static let floorMarginDB = 12.0
    static let lowestFloorDB = -65.0
    /// The floor rises this fast during sustained sound, so it follows a noisier room.
    static let floorRiseDBPerSecond = 1.0

    private let sampleRate: Double
    private let leadFrames: Int
    private let tailFrames: Int
    private var floorDB = Self.lowestFloorDB
    private var silentFrames = 0
    private var held: [Float] = []
    public private(set) var trimmedFrames = 0
    public var trimmedSeconds: Double { Double(trimmedFrames) / sampleRate }

    public init(sampleRate: Double, keptLead: Double = keptLead, keptTail: Double = keptTail) {
        self.sampleRate = sampleRate
        leadFrames = Int(keptLead * sampleRate)
        tailFrames = Int(keptTail * sampleRate)
    }

    public mutating func route(_ samples: UnsafeBufferPointer<Float>) -> Route {
        guard !samples.isEmpty else { return .keep }
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)
        let db = 10 * log10(max(power, 1e-10))
        let silent = db < min(Self.speechCeilingDB, floorDB + Self.floorMarginDB)
        let seconds = Double(samples.count) / sampleRate
        floorDB = max(Self.lowestFloorDB, min(db, floorDB + Self.floorRiseDBPerSecond * seconds))

        guard silent else {
            silentFrames = 0
            guard !held.isEmpty else { return .keep }
            defer { held.removeAll(keepingCapacity: true) }
            return .resume(held)
        }
        let before = silentFrames
        silentFrames += samples.count
        if before < leadFrames { return .keep }
        held.append(contentsOf: samples)
        if held.count > tailFrames {
            let excess = held.count - tailFrames
            held.removeFirst(excess)
            trimmedFrames += excess
        }
        return .hold
    }

    /// Discards held trailing silence. The pause's kept lead already ends the file.
    public mutating func finish() {
        trimmedFrames += held.count
        held.removeAll()
    }
}
