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
    /// AppKit may draw it on any thread, where a closure of the main actor would crash.
    static let stop: NSImage = {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { @Sendable rect in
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

/// Shows whether the microphone records, and switches it. Without access it is only a faint sign, and a
/// click leads to the page that gives access.
struct MicrophoneButton: NSViewRepresentable {
    let microphone: ScreenSession.Microphone
    let action: () -> Void

    private static func icon(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    }
    private static let on = icon("mic"), off = icon("mic.slash")

    func makeNSView(context: Context) -> PillButtonView { PillButtonView(icon: Self.on, label: "") }
    func updateNSView(_ view: PillButtonView, context: Context) {
        view.onPress = action
        switch microphone {
        case .on: view.show(Self.on, "Turn microphone off", .plain)
        case .off: view.show(Self.off, "Turn microphone on", .alert)
        case .noAccess: view.show(Self.off, "Doesn't have mic access", .faint)
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PillButtonView, context: Context) -> CGSize? {
        CGSize(width: PillButton.side, height: PillButton.side)
    }
}

final class PillButtonView: HoverButton {
    /// `alert` must not be overlooked, `faint` looks disabled.
    enum Look { case plain, alert, faint }

    var onPress: () -> Void = {}
    private var look = Look.plain { didSet { tint() } }
    override func hoverChanged() { tint() }

    private func tint() {
        contentTintColor = switch look {
        case .plain: hovered ? .labelColor : .secondaryLabelColor
        case .alert: .white
        case .faint: hovered ? .secondaryLabelColor : .tertiaryLabelColor
        }
        needsDisplay = true
    }

    func show(_ icon: NSImage?, _ label: String, _ look: Look) {
        guard tip != label else { return }
        image = icon
        tip = label
        self.look = look
    }

    init(icon: NSImage?, label: String) {
        super.init(frame: .zero)
        image = icon
        imagePosition = .imageOnly
        isBordered = false
        setButtonType(.momentaryChange)
        contentTintColor = .secondaryLabelColor
        tip = label
        setAccessibilityLabel(label)
        target = self
        action = #selector(press)
    }

    required init?(coder: NSCoder) { nil }

    // The symbol's own insets would make the round highlight an oval.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func draw(_ dirtyRect: NSRect) {
        if look == .alert {
            NSColor.systemOrange.withAlphaComponent(isHighlighted ? 0.7 : 1).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        } else if hovered || isHighlighted {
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

final class OpenPageButtonView: HoverButton {
    private var onPress: () -> Void = {}
    private var pressed = false

    func show(_ page: SystemPage, action: @escaping () -> Void) {
        onPress = action
        title = "Open Settings"
        bezelStyle = .push
        tip = "Open \(page.title) in System Settings"
        target = self
        self.action = #selector(press)
    }

    /// Once, also for a double click. The message then goes on without its button.
    @objc private func press() {
        guard !pressed else { return }
        pressed = true
        onPress()
    }
}
