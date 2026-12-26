/// Where a screen recording stands. The shortcuts, the menu, the pill's buttons and the recorder's own
/// end can all arrive at once or twice, so each step says whether it was the one that counted.
public struct ScreenSession: Equatable, Sendable {
    public enum State: Sendable { case idle, starting, recording, saving }
    /// What becomes of the recording. `download` keeps the clip too.
    public enum Ending: Sendable { case clip, download, discard }

    public private(set) var state = State.idle
    public private(set) var ending = Ending.clip
    public var isFilming: Bool { state == .starting || state == .recording }
    public init() {}

    public mutating func start() -> Bool {
        guard state == .idle else { return false }
        state = .starting
        return true
    }

    /// The recorder has its first picture.
    public mutating func ready() -> Bool {
        guard state == .starting else { return false }
        state = .recording
        return true
    }

    /// The first request decides, later ones don't count.
    public mutating func end(_ ending: Ending) -> Bool {
        guard isFilming else { return false }
        state = .saving
        self.ending = ending
        return true
    }

    /// The recorder ended, by request, at its limit or by a failure. Without a request the clip is kept.
    public mutating func ended() { _ = end(.clip) }

    public mutating func reset() { self = ScreenSession() }
}
