import AppKit
import SwiftUI

/// A tooltip for the floating pill. macOS shows its own only for the app in front, which steno never is.
final class HoverTip {
    static let shared = HoverTip()
    private var panel: NSPanel?
    private var waiting: Task<Void, Never>?
    private weak var button: NSView?

    func show(_ text: String, for button: NSView) {
        hide()
        self.button = button
        waiting = Task { [weak self, weak button] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            if let self, let button { present(text, for: button) }
        }
    }

    /// Hides the tip of `button`, or any.
    func hide(for button: NSView? = nil) {
        guard button == nil || button === self.button else { return }
        waiting?.cancel()
        waiting = nil
        self.button = nil
        panel?.orderOut(nil)
    }

    private func present(_ text: String, for button: NSView) {
        guard let window = button.window, window.isVisible, let screen = window.screen else { return }
        let panel = self.panel ?? makePanel()
        let view = NSHostingView(rootView: Text(text)
            .font(.system(size: 11)).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)))
        panel.contentView = view
        let size = view.fittingSize
        let place = window.convertToScreen(button.convert(button.bounds, to: nil))
        let x = min(max(place.midX - size.width / 2, screen.visibleFrame.minX + 4), screen.visibleFrame.maxX - size.width - 4)
        panel.setFrame(NSRect(x: x, y: place.maxY + 10, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Above the pill and a message over it.
        panel.level = .init(NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        self.panel = panel
        return panel
    }
}

/// A button in a window that is never key, of an app that is never in front.
class HoverButton: NSButton {
    var tip = "" { didSet { if tip != oldValue { setAccessibilityLabel(tip) } } }
    private(set) var hovered = false { didSet { hoverChanged() } }
    func hoverChanged() {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        HoverTip.shared.show(tip, for: self)
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        HoverTip.shared.hide(for: self)
    }
    override func mouseDown(with event: NSEvent) {
        HoverTip.shared.hide(for: self)
        super.mouseDown(with: event)
    }
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { HoverTip.shared.hide(for: self) }
    }
}
