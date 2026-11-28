import AppKit
import SwiftUI
import StenoCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, permissions, transcription, cleanup, providers, dictionary, usage
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .permissions: "Permissions"
        case .transcription: "Transcription"
        case .cleanup: "Cleanup"
        case .providers: "Providers"
        case .dictionary: "Dictionary"
        case .usage: "Usage"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .permissions: "hand.raised.fill"
        case .transcription: "waveform"
        case .cleanup: "wand.and.sparkles"
        case .providers: "server.rack"
        case .dictionary: "character.book.closed.fill"
        case .usage: "chart.bar.xaxis"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .permissions: .indigo
        case .transcription: .blue
        case .cleanup: .purple
        case .providers: .green
        case .dictionary: .orange
        case .usage: .teal
        }
    }
}

/// A System Settings style icon: a white symbol on a tinted rounded square.
struct SettingsIcon: View {
    let tab: SettingsTab
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: tab.symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tab.tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct SettingsView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var controls: GeneralSettingsControls
    let permissions: Permissions
    let usage: UsageRecorder
    let credits: ConsoleCreditsMonitor

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<SettingsTab?>(get: { navigation.tab }, set: { if let tab = $0 { navigation.tab = tab } })) {
                ForEach(SettingsTab.allCases) { tab in
                    Label { Text(tab.title) } icon: { SettingsIcon(tab: tab) }
                        .tag(tab)
                }
            }
            .frame(minWidth: 200)
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            page
                .navigationTitle(navigation.tab.title)
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 460)
        .onChange(of: navigation.tab) { _, tab in if tab != .general { controls.cancel() } }
        .onDisappear { controls.cancel() }
    }

    @ViewBuilder private var page: some View {
        switch navigation.tab {
        case .general:
            Form { GeneralSettingsSection(app: app, controls: controls) }.formStyle(.grouped)
        case .permissions:
            PermissionsView(permissions: permissions, app: app)
        case .transcription:
            Form {
                TranscriptionSettingsSection(app: app)
                TranscriptionSettingsSection(app: app, isFallback: true)
            }
            .formStyle(.grouped)
        case .cleanup:
            Form { CleanupSettingsSection(app: app) }.formStyle(.grouped)
        case .providers:
            Form { ProviderSettingsSection(app: app) }.formStyle(.grouped)
        case .dictionary:
            DictionaryTab(app: app, navigation: navigation)
        case .usage:
            UsageTab(app: app, usage: usage, credits: credits)
        }
    }
}

/// A test button with its latest result, laid out as one settings row.
struct SettingsTestRow: View {
    let testing: Bool
    let result: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if result.isEmpty {
                Text("Send a sample to check the connection.").foregroundStyle(.secondary)
            } else {
                Text(result).textSelection(.enabled).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if testing { ProgressView().controlSize(.small) }
            Button("Test", action: action).disabled(testing)
        }
    }
}

enum SettingsWindow {
    /// A System Settings style window: unified toolbar, full-height sidebar, page title in the toolbar.
    static func make(_ view: SettingsView) -> NSWindow {
        let controller = NSHostingController(rootView: view)
        controller.sceneBridgingOptions = [.title, .toolbars]
        let window = NSWindow(contentViewController: controller)
        window.styleMask.insert(.fullSizeContentView)
        window.toolbarStyle = .unified
        window.titleVisibility = .visible
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 740, height: 540))
        window.center()
        return window
    }
}
