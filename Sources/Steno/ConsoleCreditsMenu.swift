import AppKit
import StenoCore

/// The Claude API balance as one row in the steno menu, hidden until a Console
/// session is connected. The menu bar itself shows only the icon.
final class ConsoleCreditsMenu {
    let item: NSMenuItem

    init(target: AnyObject, action: Selector) {
        item = NSMenuItem(title: "Claude API balance", action: action, keyEquivalent: "")
        item.target = target
        item.image = NSImage(systemSymbolName: "creditcard", accessibilityDescription: nil)
        item.toolTip = "Open Settings → Usage"
        item.isHidden = true
    }

    func update(_ state: ConsoleCreditsState, now: Date = .now) {
        guard let text = state.menuText() else {
            item.isHidden = true
            return
        }
        item.isHidden = false
        let title = "Claude API balance: \(text)"
        item.title = title
        // A dimmed row is out of date or unknown; a current one uses the menu's own color.
        let stale = state.credits == nil || state.isStale(now: now)
        item.attributedTitle = stale
            ? NSAttributedString(string: title, attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
            : nil
        item.setAccessibilityLabel(stale ? "\(title), not current" : title)
    }
}
