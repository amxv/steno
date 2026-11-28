import SwiftUI
import StenoCore

struct CleanupSettingsSection: View {
    @ObservedObject var app: AppModel
    let commitKey: () async -> Bool
    @State private var model: String
    @State private var parameters: String
    @State private var result = ""
    @State private var testing = false
    @FocusState private var focus: Field?
    private enum Field { case model, parameters }

    init(app: AppModel, commitKey: @escaping () async -> Bool) {
        self.app = app
        self.commitKey = commitKey
        _model = State(initialValue: app.settings.cleanup.model)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try? encoder.encode(app.settings.cleanup.extraBody)
        _parameters = State(initialValue: json.flatMap { String(data: $0, encoding: .utf8) } ?? "{}")
    }

    var body: some View {
        Section("Cleanup") {
            TextField("Model", text: $model)
                .focused($focus, equals: .model)
                .onSubmit { save() }
            TextField("Extra parameters (JSON)", text: $parameters, axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .focused($focus, equals: .parameters)
                .lineLimit(1...6)
                .onSubmit { save() }
            Button(testing ? "Testing…" : "Test") { Task { await test() } }
                .disabled(testing)
            if !result.isEmpty { Text(result).textSelection(.enabled) }
        }
        .onChange(of: focus) { previous, _ in if previous != nil { save() } }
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
        guard save(), await commitKey() else { return }
        do {
            let reply = try await app.clean("um move the meeting to Tuesday no wait Wednesday",
                                            target: .init(name: "steno", style: .plain))
            let message = reply.result.skippedReason ?? reply.result.text
            result = "\(message) (\(String(format: "%.2f s", reply.seconds)))"
        } catch { result = error.localizedDescription }
    }
}
