import SwiftUI
import StenoCore

struct SettingsView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var navigation: SettingsNavigation
    @State private var draftModel: String
    @State private var draftKey = ""
    @State private var keyStored = false
    @State private var result = ""
    @State private var testing = false
    @State private var generalError = ""
    @FocusState private var focus: Field?
    private enum Field { case key, model }

    init(app: AppModel, navigation: SettingsNavigation) {
        self.app = app
        self.navigation = navigation
        _draftModel = State(initialValue: app.settings.transcription.model)
    }

    var body: some View {
        TabView(selection: $navigation.tab) {
            Form {
                Toggle("Clean up transcriptions", isOn: Binding(get: { app.settings.cleanup.enabled }, set: { enabled in
                    do { try app.save { $0.cleanup.enabled = enabled }; generalError = "" }
                    catch { generalError = error.localizedDescription }
                }))
                if !generalError.isEmpty { Text(generalError) }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }
            .tag(SettingsTab.general)
            Form {
                Section("DeepInfra") {
                    LabeledContent("API key") {
                        SecureField(keyStored ? "Replace saved key" : "Enter API key", text: $draftKey)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .focused($focus, equals: .key)
                            .onSubmit { Task { await commitKey() } }
                    }
                }
                Section("Transcription") {
                    LabeledContent("Model") {
                        HStack {
                            TextField("Model ID", text: $draftModel)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .focused($focus, equals: .model)
                                .onSubmit { saveModel() }
                            Menu {
                                ForEach(TranscriptionSettings.knownModels, id: \.self) { model in
                                    Button(model) { draftModel = model; saveModel() }
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .accessibilityLabel("Choose model")
                            .menuIndicator(.hidden).fixedSize()
                        }
                    }
                    Button(testing ? "Testing…" : "Test") { Task { await test() } }
                        .disabled(testing)
                    if !result.isEmpty { Text(result).textSelection(.enabled) }
                }
                FallbackSettingsSection(app: app)
                CleanupSettingsSection(app: app, commitKey: commitKey)
            }
            .formStyle(.grouped)
            .tabItem { Label("Models", systemImage: "waveform") }
            .tag(SettingsTab.models)
            DictionaryTab(app: app, navigation: navigation)
                .tabItem { Label("Dictionary", systemImage: "character.book.closed") }
                .tag(SettingsTab.dictionary)
        }
        .frame(minWidth: 480, minHeight: 260)
        .task {
            do { keyStored = try await app.secrets.key(for: Provider.deepInfra.id) != nil }
            catch { result = error.localizedDescription }
        }
        .onChange(of: focus) { previous, _ in
            if previous == .model { saveModel() }
            if previous == .key { Task { await commitKey() } }
        }
    }

    @discardableResult private func saveModel() -> Bool {
        let model = draftModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { result = "Enter a transcription model ID."; return false }
        guard model != app.settings.transcription.model else { return true }
        do { try app.save { $0.transcription.model = model }; return true }
        catch { result = error.localizedDescription; return false }
    }

    @discardableResult private func commitKey() async -> Bool {
        let value = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return true }
        do {
            try await app.secrets.setKey(value, for: Provider.deepInfra.id)
            if draftKey.trimmingCharacters(in: .whitespacesAndNewlines) == value { draftKey = "" }
            keyStored = true
            return true
        } catch { result = error.localizedDescription; return false }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        guard saveModel(), await commitKey() else { return }
        do {
            let pipeline = app.transcriptionPipeline
            let audio = try Data(contentsOf: TranscriptionPipeline.testClip())
            let start = ContinuousClock.now
            let text = try await pipeline.request(pipeline.settings.transcription.primary, audio: audio)
            result = "\(text) (\(String(format: "%.2f s", start.duration(to: .now).secondsValue)))"
        } catch { result = error.localizedDescription }
    }
}
