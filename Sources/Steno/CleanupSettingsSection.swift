import CoreGraphics
import SwiftUI
import StenoCore

struct CleanupSettingsSection: View {
    @ObservedObject var app: AppModel
    @State private var model: String
    @State private var parameters: String
    @State private var result = ""
    @State private var testing = false
    @State private var toggleError = ""
    @State private var custom = false
    @State private var missingKey = false
    @State private var screenRecording = CGPreflightScreenCaptureAccess()
    @State private var instructions: String
    /// The saved text the field last showed. Only a change the user typed is saved,
    /// so an edit from `steno instructions` is never overwritten with stale text.
    @State private var shownInstructions: String
    @State private var instructionsResult = ""
    @FocusState private var editingParameters: Bool
    @FocusState private var editingInstructions: Bool

    init(app: AppModel) {
        self.app = app
        _model = State(initialValue: app.settings.cleanup.model)
        _parameters = State(initialValue: Self.json(app.settings.cleanup.extraBody))
        _instructions = State(initialValue: app.settings.cleanup.customInstructions)
        _shownInstructions = State(initialValue: app.settings.cleanup.customInstructions)
    }

    private static func json(_ body: [String: JSONValue]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(body)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private var catalogTag: String { ModelCatalog.cleanupChoice(for: app.settings.cleanup)?.id ?? customModelTag }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { app.settings.cleanup.enabled }, set: { enabled in
                do { try app.save { $0.cleanup.enabled = enabled }; toggleError = "" }
                catch { toggleError = error.localizedDescription }
            })) {
                Text("Clean up transcriptions")
                Text("Smooth speech into written text: punctuation, fillers, false starts and misheard words.")
            }
            Toggle(isOn: Binding(get: { app.settings.cleanup.screenContext }, set: { on in
                do { try app.save { $0.cleanup.screenContext = on }; toggleError = "" }
                catch { toggleError = error.localizedDescription }
            })) {
                Text("Use screen context")
                Text("Send a screenshot of the window you start recording in, with the names read from it, so cleanup spells names and terms the way they appear on screen.")
            }
            .disabled(!app.settings.cleanup.enabled)
            if app.settings.cleanup.enabled && app.settings.cleanup.screenContext && !screenRecording {
                SettingsMessage("Screen Recording is off, so cleanup gets only the names steno reads through Accessibility.\n\(SystemPage.screenRecording.instruction)", page: .screenRecording)
            }
            if !toggleError.isEmpty { SettingsMessage(toggleError) }
        } footer: {
            Text("If cleanup fails or is slow, steno pastes the transcript with your dictionary corrections. Screen context goes only to the cleanup provider and is never saved. Password fields and password managers are skipped, and DeepInfra models get the names without the screenshot.")
                .settingsFooter()
        }
        .onAppear { screenRecording = CGPreflightScreenCaptureAccess() }
        Section {
            TextField("Custom instructions", text: $instructions,
                      prompt: Text("For example: I dictate prompts for coding agents. Keep every request as a request to the agent."),
                      axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($editingInstructions)
                .lineLimit(3...12)
            if !instructionsResult.isEmpty { SettingsMessage(instructionsResult) }
        } header: {
            Text("Custom instructions")
        } footer: {
            Text("Rules in your own words that cleanup follows for every dictation. They go to the cleanup provider with each request, and where one conflicts with steno's own rules, yours wins.")
                .settingsFooter()
        }
        .onChange(of: editingInstructions) { _, focused in if !focused { saveInstructions() } }
        .onChange(of: app.settings.cleanup.customInstructions) { _, saved in
            // Another process saved new instructions; show them unless the user is typing.
            guard !editingInstructions, instructions == shownInstructions else { return }
            instructions = saved
            shownInstructions = saved
        }
        .onDisappear { saveInstructions() }
        Section {
            Picker("Model", selection: Binding(get: { custom ? customModelTag : catalogTag }, set: { choose($0) })) {
                Section("DeepInfra") {
                    ForEach(ModelCatalog.cleanup.filter { $0.provider.kind == .openAI }) { Text($0.name).tag($0.id) }
                }
                Section("Anthropic") {
                    ForEach(ModelCatalog.cleanup.filter { $0.provider.kind == .anthropic }) { Text($0.name).tag($0.id) }
                }
                Divider()
                Text("Custom…").tag(customModelTag)
            }
            if missingKey {
                SettingsMessage("\(ModelCatalog.cleanupChoice(for: app.settings.cleanup)?.name ?? "This model") needs an Anthropic API key. Until you add one under Providers → Anthropic → Edit…, cleanup uses \(ModelCatalog.keylessCleanup.name) on DeepInfra.")
            }
            if custom || catalogTag == customModelTag {
                ModelSelectionFields(providers: app.settings.providers, providerID: Binding(get: { app.settings.cleanup.providerID }, set: { id in
                    do { try app.save { $0.cleanup.providerID = id }; result = "" }
                    catch { result = error.localizedDescription }
                }), model: $model) { _ = save() }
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
            }
            SettingsTestRow(testing: testing, result: result) { Task { await test() } }
        } header: {
            Text("Model")
        } footer: {
            Text("A fast model keeps paste latency low. Long dictations are cleaned in parallel parts. Claude models need an Anthropic API key in Providers.")
                .settingsFooter()
        }
        .onChange(of: editingParameters) { _, focused in if !focused { save() } }
        .task(id: app.settings.cleanup) { missingKey = await app.needsAnthropicKey(app.settings.cleanup) }
    }

    /// Applies a catalog model with its request settings, adding its provider if needed.
    private func choose(_ tag: String) {
        guard tag != customModelTag, let choice = ModelCatalog.cleanup(id: tag) else {
            custom = true
            return
        }
        custom = false
        do {
            try app.save { settings in
                settings.cleanup = choice.applied(to: settings.cleanup)
                if !settings.providers.contains(where: { $0.id == choice.provider.id }) { settings.providers.append(choice.provider) }
            }
            model = choice.model
            parameters = Self.json(choice.extraBody)
            result = ""
        } catch { result = error.localizedDescription; return }

    }

    private func saveInstructions() {
        let text = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = CleanupSettings.customInstructionsLimit
        instructionsResult = text.count > limit ? "Only the first \(limit.formatted()) characters are sent." : ""
        guard text != shownInstructions.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        do {
            try app.save { $0.cleanup.customInstructions = text }
            shownInstructions = app.settings.cleanup.customInstructions
            instructions = shownInstructions
        } catch { instructionsResult = error.localizedDescription }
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
