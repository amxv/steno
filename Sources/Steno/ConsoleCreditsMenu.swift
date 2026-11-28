import AppKit
import StenoCore

/// The Claude API balance as one row in the steno menu, hidden until a Console
/// session is connected. The menu bar itself shows only the icon.
final class ConsoleCreditsMenu {
    let item: NSMenuItem
    /// What the row shows now, so an update that changes nothing leaves the open menu alone.
    private var shown: ConsoleCreditsState.MenuRow?

    init(target: AnyObject, action: Selector) {
        item = NSMenuItem(title: "Claude API balance", action: action, keyEquivalent: "")
        item.target = target
        item.image = NSImage(systemSymbolName: "creditcard", accessibilityDescription: nil)
        item.toolTip = "Open Settings → Usage"
        item.isHidden = true
    }

    /// Safe while the menu is open: AppKit redraws the row in place.
    func update(_ state: ConsoleCreditsState, now: Date = .now) {
        let row = state.menuRow(now: now)
        guard row != shown else { return }
        shown = row
        guard let row else {
            item.isHidden = true
            return
        }
        item.title = row.title
        // A dimmed row is out of date or unknown; a current one uses the menu's own color.
        item.attributedTitle = row.dimmed
            ? NSAttributedString(string: row.title, attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
            : nil
        item.setAccessibilityLabel(row.dimmed ? "\(row.title), not current" : row.title)
        item.isHidden = false
    }
}
