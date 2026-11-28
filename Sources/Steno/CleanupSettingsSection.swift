import SwiftUI
import StenoCore

struct CleanupSettingsSection: View {
    @ObservedObject var app: AppModel
    @State private var model: String
    @State private var parameters: String
    @State private var result = ""
    @State private var testing = false
    @State private var toggleError = ""
    @FocusState private var editingParameters: Bool

    init(app: AppModel) {
        self.app = app
        _model = State(initialValue: app.settings.cleanup.model)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try? encoder.encode(app.settings.cleanup.extraBody)
        _parameters = State(initialValue: json.flatMap { String(data: $0, encoding: .utf8) } ?? "{}")
    }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { app.settings.cleanup.enabled }, set: { enabled in
                do { try app.save { $0.cleanup.enabled = enabled }; toggleError = "" }
                catch { toggleError = error.localizedDescription }
            })) {
                Text("Clean up transcriptions")
                Text("Smooth speech into written text: punctuation, fillers, false starts and misheard words.")
            }
            if !toggleError.isEmpty { SettingsMessage(toggleError) }
        } footer: {
            Text("If cleanup fails or is slow, steno pastes the transcript with your dictionary corrections.")
                .settingsFooter()
        }
        Section {
            ModelSelectionFields(providers: app.settings.providers, providerID: Binding(get: { app.settings.cleanup.providerID }, set: { id in
                do { try app.save { $0.cleanup.providerID = id }; result = "" }
                catch { result = error.localizedDescription }
            }), model: $model, knownModels: [CleanupSettings().model]) { _ = save() }
            LabeledContent {
                TextField("Extra parameters", text: $parameters, prompt: Text("{}"), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .focused($editingParameters)
                    .lineLimit(1...6)
                    .onSubmit { save() }
            } label: {
                Text("Extra parameters")
                Text("JSON merged into each request.")
            }
            SettingsTestRow(testing: testing, result: result) { Task { await test() } }
        } header: {
            Text("Model")
        } footer: {
            Text("A fast model keeps paste latency low. Long dictations are cleaned in parallel parts.")
                .settingsFooter()
        }
        .onChange(of: editingParameters) { _, focused in if !focused { save() } }
    }

    @discardableResult private func save() -> Bool {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { result = "Enter a cleanup model ID."; return false }
        guard let object = try? JSONDecoder().decode([String: JSONValue].self, from: Data(parameters.utf8))
        else { result = "Extra parameters must be a JSON object."; return false }
        guard name != app.settings.cleanup.model || object != app.settings.cleanup.extraBody else { return true }
        do {
            try app.save {
                $0.cleanup.model = name
                $0.cleanup.extraBody = object
            }
            result = ""
            return true
        } catch { result = error.localizedDescription; return false }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        guard save() else { return }
        do {
            let reply = try await app.clean("um move the meeting to Tuesday no wait Wednesday",
                                            target: .init(name: "steno", style: .plain))
            let message = reply.result.skippedReason ?? reply.result.text
            result = "\(message) (\(String(format: "%.2f s", reply.seconds)))"
        } catch { result = error.localizedDescription }
    }
}
