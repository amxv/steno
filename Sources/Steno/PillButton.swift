import AppKit
import StenoCore
import SwiftUI

/// An icon in the floating pill. It is an AppKit button because the pill's window is never key and
/// steno is never in front, and the first click has to count all the same.
struct PillButton: NSViewRepresentable {
    static let side: CGFloat = 24

    let icon: NSImage?
    let label: String
    let action: () -> Void

    /// Drawn on whole pixels. The symbol for it looks squashed on a display that isn't Retina.
    static let stop: NSImage = {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
    static let download = NSImage(systemSymbolName: "arrow.down.to.line", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
    static let discard = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))

    func makeNSView(context: Context) -> PillButtonView { PillButtonView(icon: icon, label: label) }
    func updateNSView(_ view: PillButtonView, context: Context) { view.onPress = action }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PillButtonView, context: Context) -> CGSize? {
        CGSize(width: Self.side, height: Self.side)
    }
}

final class PillButtonView: NSButton {
    var onPress: () -> Void = {}
    private var hovered = false { didSet { contentTintColor = hovered ? .labelColor : .secondaryLabelColor; needsDisplay = true } }

    init(icon: NSImage?, label: String) {
        super.init(frame: .zero)
        image = icon
        imagePosition = .imageOnly
        isBordered = false
        setButtonType(.momentaryChange)
        contentTintColor = .secondaryLabelColor
        toolTip = label
        setAccessibilityLabel(label)
        target = self
        action = #selector(press)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    // The symbol's own insets would make the round highlight an oval.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || isHighlighted {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.2 : 0.1).setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        super.draw(dirtyRect)
    }

    @objc private func press() { onPress() }
}

/// Opens the page of System Settings that a message is about.
struct OpenPageButton: NSViewRepresentable {
    let page: SystemPage
    let action: () -> Void

    func makeNSView(context: Context) -> OpenPageButtonView { OpenPageButtonView(frame: .zero) }
    func updateNSView(_ view: OpenPageButtonView, context: Context) { view.show(page, action: action) }
}

final class OpenPageButtonView: NSButton {
    private var onPress: () -> Void = {}
    private var pressed = false

    func show(_ page: SystemPage, action: @escaping () -> Void) {
        onPress = action
        title = "Open Settings"
        bezelStyle = .push
        toolTip = "Open \(page.title) in System Settings"
        setAccessibilityLabel(toolTip)
        target = self
        self.action = #selector(press)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Once, also for a double click. The message then goes on without its button.
    @objc private func press() {
        guard !pressed else { return }
        pressed = true
        onPress()
    }
}
