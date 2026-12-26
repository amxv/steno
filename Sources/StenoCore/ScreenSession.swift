/// Where a screen recording stands. The shortcuts, the menu, the pill's buttons and the recorder's own
/// end can all arrive at once or twice, so each step says whether it was the one that counted.
public struct ScreenSession: Equatable, Sendable {
    public enum State: Sendable { case idle, starting, recording, saving }
    /// What becomes of the recording. `download` keeps the clip too.
    public enum Ending: Sendable { case clip, download, discard }

    public private(set) var state = State.idle
    public private(set) var ending = Ending.clip
    /// `off` is the user's choice for now, `noAccess` is macOS's for the whole recording.
    public enum Microphone: Sendable { case on, off, noAccess }
    public private(set) var microphone = Microphone.on
    public var isFilming: Bool { state == .starting || state == .recording }
    public init() {}

    public mutating func start() -> Bool {
        guard state == .idle else { return false }
        state = .starting
        return true
    }

    /// The recorder has its first picture. The microphone is on, if there is one.
    public mutating func ready(hasMicrophone: Bool = true) -> Bool {
        guard state == .starting else { return false }
        state = .recording
        microphone = hasMicrophone ? .on : .noAccess
        return true
    }

    /// Every click counts. `send` tells the recorder, before anything else because the sound goes on
    /// meanwhile. What the user sees changes only once that worked: a microphone that shows as off while
    /// it records would be worse than one that can't be switched. Returns what went wrong.
    public mutating func switchMicrophone(_ send: (_ on: Bool) -> Bool) -> Problem? {
        guard state == .recording, microphone != .noAccess else { return nil }
        let on = microphone == .off
        guard send(on) else {
            return Problem(on ? "Could not switch your microphone on. It is still off."
                              : "Could not switch your microphone off. It is still recording you.")
        }
        microphone = on ? .on : .off
        return nil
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
