import StenoCore
import SwiftUI

struct TranscriptionSettingsSection: View {
    @ObservedObject var app: AppModel
    var isFallback = false
    @State private var draft = ""
    @State private var result = ""
    @State private var testing = false

    private var config: TranscriptionSettings { app.settings.transcription }
    private var selection: TranscriptionModel? { isFallback ? config.fallback : config.primary }

    var body: some View {
        Section {
            if isFallback {
                Toggle(isOn: Binding(get: { selection != nil }, set: { setEnabled($0) })) {
                    Text("Use a fallback model")
                    Text("Race a second model when the primary is slow or fails.")
                }
            }
            if let selection {
                ModelSelectionFields(providers: app.settings.providers, providerID: Binding(get: { selection.providerID }, set: {
                    _ = save(providerID: $0)
                }), model: $draft, knownModels: TranscriptionSettings.knownModels) { _ = save() }
                SettingsTestRow(testing: testing, result: result) { Task { await test() } }
            } else if !result.isEmpty {
                SettingsMessage(result)
            }
        } header: {
            Text(isFallback ? "Fallback" : "Primary model")
        } footer: {
            Text(isFallback ? "The first model to answer supplies the transcript."
                 : "Long pauses are shortened before upload, so thinking time costs no transcription time.")
                .settingsFooter()
        }
        .onChange(of: selection, initial: true) { _, selected in draft = selected?.model ?? ""; result = "" }
    }

    private func setEnabled(_ enabled: Bool) {
        do {
            let seeded = app.settings.providers.contains { $0.id == Provider.deepInfra.id }
            let suggestion = seeded ? TranscriptionSettings.defaultFallback : config.primary
            try app.save { $0.transcription.fallback = enabled ? suggestion : nil }
        } catch { result = error.localizedDescription }
    }

    private func save(providerID: String? = nil) -> Bool {
        guard let selected = selection else { return false }
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { result = "Enter a transcription model ID."; return false }
        let next = TranscriptionModel(providerID: providerID ?? selected.providerID, model: name)
        guard next != selected else { return true }
        do {
            try app.save {
                if isFallback { $0.transcription.fallback = next }
                else { $0.transcription.providerID = next.providerID; $0.transcription.model = next.model }
            }
            return true
        } catch { result = error.localizedDescription; return false }
    }

    private func test() async {
        guard save(), let selected = selection else { return }
        testing = true
        defer { testing = false }
        do {
            let bytes = try Data(contentsOf: TranscriptionPipeline.testClip())
            let start = ContinuousClock.now
            let reply = try await app.transcriptionPipeline.request(selected, audio: bytes)
            guard selected == selection else { return }
            result = "\(reply) (\(String(format: "%.2f s", start.duration(to: .now).secondsValue)))"
        } catch {
            if selected == selection { result = error.localizedDescription }
        }
    }
}
