import AppKit
import SwiftUI

enum HUDState {
    case recording(level: Double, elapsed: Double, keyRejected: Bool = false)
    case working(String)
    case toast(String)
    case error(String)
}

struct HUDContent: View {
    let state: HUDState

    var body: some View {
        HStack(spacing: 10) {
            switch state {
            case let .recording(level, elapsed, keyRejected):
                Image(systemName: "mic.fill").foregroundStyle(.red)
                HStack(alignment: .center, spacing: 3) {
                    ForEach(0..<12) { index in
                        Capsule().fill(index < Int(ceil(level * 12)) ? Color.primary : Color.secondary.opacity(0.25))
                            .frame(width: 3, height: CGFloat(6 + index))
                    }
                }
                Text(String(format: "%d:%02d", Int(elapsed) / 60, Int(elapsed) % 60))
                    .monospacedDigit().foregroundStyle(.secondary)
                if keyRejected { Text("Transcription key rejected").foregroundStyle(.orange) }
            case let .working(label):
                ProgressView().controlSize(.small)
                Text(label)
            case let .toast(message):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(message)
            case let .error(message):
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                Text(message)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(maxWidth: 428)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class HUDController {
    private var panel: NSPanel?
    private var host: NSHostingController<HUDContent>?
    private var dismissal: Task<Void, Never>?

    func show(_ state: HUDState) {
        dismissal?.cancel()
        guard let screen = NSScreen.main else { return }
        let panel = layoutPanel(state, in: screen.visibleFrame)
        if !panel.isVisible { panel.orderFrontRegardless() }
        switch state {
        case .toast: dismiss(after: .seconds(1.6))
        case .error: dismiss(after: .seconds(5))
        default: break
        }
    }

    func layoutPanel(_ state: HUDState, in visible: NSRect) -> NSPanel {
        let panel = self.panel ?? makePanel()
        let view = HUDContent(state: state)
        if let host {
            host.rootView = view
        } else {
            let host = NSHostingController(rootView: view)
            panel.contentView?.addSubview(host.view)
            self.host = host
        }
        guard let host else { return panel }
        let width = min(max(120, host.view.fittingSize.width), min(visible.width, 460))
        let fit = host.sizeThatFits(in: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        let size = NSSize(width: width, height: max(36, ceil(fit.height)))
        panel.setFrame(NSRect(x: visible.midX - width / 2, y: visible.minY + 18, width: width, height: size.height),
                       display: true)
        host.view.frame = NSRect(origin: .zero, size: size)
        return panel
    }

    func pulse() {
        guard let panel, panel.isVisible else { return }
        panel.alphaValue = 0.55
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel?.alphaValue = 1
    }

    private func dismiss(after duration: Duration) {
        dismissal = Task {
            do { try await Task.sleep(for: duration) } catch { return }
            hide()
        }
    }

    private func makePanel() -> NSPanel {
        let panel = HUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 18
        effect.layer?.masksToBounds = true
        panel.contentView = effect
        self.panel = panel
        return panel
    }
}
