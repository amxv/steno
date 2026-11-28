import AppKit
import StenoCore

/// The Claude Console balance beside the menu bar icon and as a row in the steno
/// menu. Both stay hidden until a Console session is connected.
final class ConsoleCreditsMenu {
    let item: NSMenuItem
    private weak var statusItem: NSStatusItem?

    init(statusItem: NSStatusItem, target: AnyObject, action: Selector) {
        self.statusItem = statusItem
        item = NSMenuItem(title: "Claude Credits", action: action, keyEquivalent: "")
        item.target = target
        item.image = NSImage(systemSymbolName: "creditcard", accessibilityDescription: nil)
        item.isHidden = true
    }

    func update(_ state: ConsoleCreditsState, showInMenuBar: Bool, now: Date = .now) {
        guard let text = state.menuBarText() else {
            item.isHidden = true
            show(nil, stale: false)
            return
        }
        let detail = state.menuDetail(now: now)
        item.isHidden = false
        item.title = "Claude Credits: \(text)"
        item.subtitle = detail
        item.toolTip = "Open Settings → Usage"
        let stale = state.credits == nil || state.isStale(now: now)
        show(showInMenuBar ? text : nil, stale: stale)
        statusItem?.button?.toolTip = showInMenuBar ? "steno dictation\nClaude Credits: \(text)\n\(detail)" : "steno dictation"
    }

    private func show(_ text: String?, stale: Bool) {
        guard let button = statusItem?.button else { return }
        guard let text else {
            statusItem?.length = NSStatusItem.squareLength
            button.attributedTitle = NSAttributedString()
            button.imagePosition = .imageOnly
            return
        }
        statusItem?.length = NSStatusItem.variableLength
        button.imagePosition = .imageLeading
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .baselineOffset: 0.5,
        ]
        // A dimmed balance is out of date or unknown; a current one uses the menu bar's own color.
        if stale { attributes[.foregroundColor] = NSColor.secondaryLabelColor }
        button.attributedTitle = NSAttributedString(string: " " + text, attributes: attributes)
        button.setAccessibilityLabel("steno, Claude credits \(text)\(stale ? ", not current" : "")")
    }
}
