import AppKit
import SwiftUI
import StenoCore

enum HUDState {
    case recording(meter: SpeechMeter, elapsed: Double, palette: RecordingPalette, keyRejected: Bool = false, audioOnly: Bool = false, systemAudio: Bool = false)
    case screen(elapsed: Double)
    case working(String)
    case toast(String)
    case error(String)
}

struct HUDContent: View {
    let state: HUDState

    var body: some View {
        switch state {
        case let .recording(meter, elapsed, palette, keyRejected, audioOnly, systemAudio):
            HStack(spacing: 6) {
                RecordingOrb(meter: meter, palette: palette)
                    .frame(width: RecordingOrbView.side, height: RecordingOrbView.side)
                if systemAudio {
                    Text(audioOnly ? "Audio · Mic + System" : "Dictation · Mic + System")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.trailing, audioOnly || keyRejected ? 0 : 14)
                }
                if audioOnly {
                    Text(String(format: systemAudio ? "%d:%02d" : "Audio  %d:%02d", Int(elapsed) / 60, Int(elapsed) % 60))
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .padding(.trailing, 16)
                } else if keyRejected {
                    Text("Transcription key rejected")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.trailing, 16)
                }
            }
            .padding(2)
            .background {
                if keyRejected || audioOnly || systemAudio {
                    Capsule().fill(.regularMaterial)
                        .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(keyRejected ? "Recording, transcription key rejected" : audioOnly ? "Recording audio" : "Recording")
            .accessibilityValue(Text("\(Int(elapsed)) seconds\(systemAudio ? ", microphone and system audio" : "")"))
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
                case let .screen(elapsed):
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Text("Screen  \(Clip.clock(elapsed))").monospacedDigit()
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

private struct RecordingOrb: NSViewRepresentable {
    let meter: SpeechMeter
    let palette: RecordingPalette

    func makeNSView(context: Context) -> RecordingOrbView { RecordingOrbView(frame: .zero) }

    func updateNSView(_ view: RecordingOrbView, context: Context) {
        view.update(meter: meter, palette: palette)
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
        // The window's shadow can't follow layers that animate, so the floating indicator casts its own.
        if case .recording(_, _, _, false, false, false) = state { panel.hasShadow = false } else { panel.hasShadow = true }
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
