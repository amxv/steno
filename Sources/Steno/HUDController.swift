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

    let samples: [Double]

    var body: some View {
        switch state {
        case let .recording(_, elapsed, keyRejected):
            HStack(spacing: 8) {
                HStack(spacing: 2.5) {
                    ForEach(samples.indices, id: \.self) { i in
                        let position = Double(i) / Double(samples.count - 1)
                        let envelope = 0.42 + 0.58 * sin(.pi * position)
                        let height = 3 + 19 * envelope * pow(samples[i], 1.35)
                        Capsule().fill(.white).frame(width: 2.8, height: height)
                    }
                }
                .animation(.easeInOut(duration: 0.09), value: samples)
                if keyRejected { Text("Transcription key rejected").foregroundStyle(.orange) }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(.black, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(keyRejected ? "Recording, transcription key rejected" : "Recording")
            .accessibilityValue(Text("\(Int(elapsed)) seconds"))
        default:
            HStack(spacing: 10) {
                switch state {
                case let .working(label):
                    ProgressView().controlSize(.small)
                    Text(label)
                case let .toast(message):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(message)
                case let .error(message):
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(message)
                case .recording: EmptyView()
                }
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minWidth: 120)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class HUDController {
    private var samples = Array(repeating: 0.0, count: 11)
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
        if case let .recording(level, elapsed, _) = state {
            if elapsed == 0 { samples = Array(repeating: 0, count: samples.count) }
            samples.removeFirst()
            samples.append(min(1, max(0, level)))
        }
        let view = HUDContent(state: state, samples: samples)
        if let host {
            host.rootView = view
        } else {
            let host = NSHostingController(rootView: view)
            panel.contentView?.addSubview(host.view)
            self.host = host
        }
        guard let host else { return panel }
        let width = min(ceil(host.sizeThatFits(in: NSSize(width: 460, height: 160)).width), visible.width)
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
        panel.contentView = NSView()
        self.panel = panel
        return panel
    }
}
