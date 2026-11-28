import SwiftUI
import StenoCore

struct SettingsView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var controls: GeneralSettingsControls
    @State private var generalError = ""

    var body: some View {
        TabView(selection: $navigation.tab) {
            Form {
                GeneralSettingsSection(app: app, controls: controls)
                Toggle("Clean up transcriptions", isOn: Binding(get: { app.settings.cleanup.enabled }, set: { enabled in
                    do { try app.save { $0.cleanup.enabled = enabled }; generalError = "" }
                    catch { generalError = error.localizedDescription }
                }))
                if !generalError.isEmpty { Text(generalError) }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }
            .tag(SettingsTab.general)
            .onDisappear { controls.cancel() }
            Form {
                ProviderSettingsSection(app: app)
                TranscriptionSettingsSection(app: app)
                TranscriptionSettingsSection(app: app, isFallback: true)
                CleanupSettingsSection(app: app)
            }
            .formStyle(.grouped)
            .tabItem { Label("Models", systemImage: "waveform") }
            .tag(SettingsTab.models)
            DictionaryTab(app: app, navigation: navigation)
                .tabItem { Label("Dictionary", systemImage: "character.book.closed") }
                .tag(SettingsTab.dictionary)
        }
        .frame(minWidth: 480, minHeight: 260)
        .onChange(of: navigation.tab) { _, tab in if tab != .general { controls.cancel() } }
    }
}
