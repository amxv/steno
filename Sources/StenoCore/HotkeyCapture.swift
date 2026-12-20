/// Consumes one gesture on the tap thread. Finish after release so the recorded
/// shortcut's repeat or key-up cannot reach the focused app or trigger dictation.
public struct HotkeyCapture {
    public enum Result: Sendable, Equatable { case selected(HotkeyBinding), cancelled, invalid }
    private var pending: Result?
    private var heldKeys = Set<Int>()
    private var candidate: HotkeyGestureRecognizer?
    private var sawInput = false
    /// Modifiers held together with fn, for an fn chord such as fn with Control.
    private var fnChord = Set<HotkeyBinding.Modifier>()

    public init() {}

    public mutating func handle(_ event: HotkeyEvent) -> Result? {
        guard event.source != HotkeyEvent.stenoSource, !event.isRepeat else { return nil }
        if !sawInput, event.kind == .keyUp { return nil }
        let hadHeldKey = !heldKeys.isEmpty
        if event.kind == .keyDown { heldKeys.insert(event.code) }
        if event.kind == .keyUp { heldKeys.remove(event.code) }

        if event.code == 53, event.kind == .keyDown { pending = .cancelled }
        if pending == nil {
            if !sawInput, !hadHeldKey {
                let key = HotkeyBinding.Key.allCases.first { $0.code == event.code || ($0 == .fn && event.code == 179) }
                if let key { candidate = HotkeyGestureRecognizer(binding: .modifierTap(key)) }
            }
            if candidate?.handle(event, active: false).intent == .toggle, let candidate {
                pending = .selected(candidate.binding)
            } else if event.kind == .keyDown && event.code != 179 {
                let modifiers = HotkeyBinding.Modifier.allCases.filter { event.flags & $0.flag != 0 }
                pending = HotkeyBinding.combination(code: event.code, modifiers: modifiers).map(Result.selected) ?? .invalid
            }
        }
        if event.flags & HotkeyEvent.fnFlag != 0 {
            fnChord.formUnion(HotkeyBinding.Modifier.allCases.filter { event.flags & $0.flag != 0 })
        }
        sawInput = true
        guard heldKeys.isEmpty, event.flags & HotkeyBinding.Modifier.mask == 0 else { return nil }
        // The globe key has two event streams. The tap recognizer waits for both releases.
        if event.kind == .flagsChanged && event.flags & HotkeyEvent.fnFlag != 0 { return nil }
        if let pending { return pending }
        if event.code == 63 || event.code == 179 {
            // A second release can still be outstanding, even if the flags already cleared.
            if candidate?.modifierIsHeld == true { return nil }
        }
        return HotkeyBinding.chord(.fn, modifiers: HotkeyBinding.Modifier.allCases.filter(fnChord.contains))
            .map(Result.selected) ?? .invalid
    }
}
