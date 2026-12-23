import AppKit
import StenoCore

/// Puts text on the clipboard and pastes it into the focused field.
enum Paster {
    struct Target {
        let focus: FocusInspection
        fileprivate let events: (down: CGEvent, up: CGEvent)?
    }

    /// Without `events` nothing editable is focused, or steno may not paste.
    static func find() async -> Target {
        let focus = await FocusInspector.inspect()
        let editable = focus.accessible && focus.facts.verdict != .notEditable && AXIsProcessTrusted()
        return Target(focus: focus, events: editable ? PasteShortcut.events() : nil)
    }

    /// Whether it pasted. Nil if even the clipboard refused the text.
    static func put(_ text: String, into target: Target) -> Bool? {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else { return nil }
        guard let events = target.events else { return false }
        events.down.post(tap: .cghidEventTap)
        events.up.post(tap: .cghidEventTap)
        return true
    }
}
