import StenoCore
import SwiftUI

struct FallbackSettingsSection: View {
    @ObservedObject var app: AppModel
    @State private var draft = ""
    @State private var error = ""
    @FocusState private var editing: Bool

    private var fallback: TranscriptionModel? { app.settings.transcription.fallback }

    var body: some View {
        Section("Fallback transcription") {
            Toggle("Use a fallback model", isOn: Binding(get: { fallback != nil }, set: {
                save($0 ? TranscriptionSettings.defaultFallback : nil)
            }))
            if let selected = fallback {
                Picker("Provider", selection: Binding(get: { selected.providerID }, set: {
                    save(.init(providerID: $0, model: selected.model))
                })) {
                    ForEach(app.settings.providers) { Text($0.name).tag($0.id) }
                }
                TextField("Model ID", text: $draft)
                    .focused($editing)
                    .onSubmit { saveModel() }
                    .onChange(of: editing) { _, focused in if !focused { saveModel() } }
            }
            if !error.isEmpty { Text(error) }
        }
        .onChange(of: fallback, initial: true) { _, selection in draft = selection?.model ?? "" }
    }

    private func saveModel() {
        guard var selection = fallback else { return }
        let model = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { error = "Enter a fallback model ID."; return }
        selection.model = model
        save(selection)
    }

    private func save(_ selection: TranscriptionModel?) {
        do {
            if selection != fallback { try app.save { $0.transcription.fallback = selection } }
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}
