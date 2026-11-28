import CoreGraphics

/// Construct both halves before posting either. Building the shortcut never posts input.
public enum PasteShortcut {
    public static func events() -> (down: CGEvent, up: CGEvent)? {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false)
        else { return nil }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: HotkeyEvent.stenoSource)
        }
        return (down, up)
    }
}
