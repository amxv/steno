import SwiftUI
import StenoCore

struct ProviderSettingsSection: View {
    @ObservedObject var app: AppModel
    @State private var editor: ProviderDraft?

    var body: some View {
        Section {
            ForEach(app.settings.providers) { provider in
                HStack(spacing: 10) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name)
                        Text(provider.baseURL.absoluteString).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Edit…") { editor = ProviderDraft(provider) }
                }
            }
        } header: {
            Text("OpenAI-compatible providers")
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text("API keys are stored in your login Keychain.").settingsFooter()
                Button("Add Provider…") { editor = ProviderDraft(nil) }
            }
        }
        .sheet(item: $editor) { draft in ProviderEditor(app: app, draft: draft) }
    }
}

private struct ProviderDraft: Identifiable {
    let id: String
    let provider: Provider?
    init(_ provider: Provider?) {
        self.provider = provider
        id = provider?.id ?? UUID().uuidString
    }
}

private struct ProviderEditor: View {
    @ObservedObject var app: AppModel
    let draft: ProviderDraft
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var baseURL: String
    @State private var key = ""
    @State private var hasKey = false
    @State private var busy = false
    @State private var message = ""

    init(app: AppModel, draft: ProviderDraft) {
        self.app = app
        self.draft = draft
        _name = State(initialValue: draft.provider?.name ?? "")
        _baseURL = State(initialValue: draft.provider?.baseURL.absoluteString ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("DeepInfra"))
                    TextField("Base URL", text: $baseURL, prompt: Text("https://example.com/v1"))
                    SecureField("API key", text: $key, prompt: Text(hasKey ? "Keep saved key" : "Enter API key"))
                } header: {
                    Text(draft.provider == nil ? "Add Provider" : "Edit Provider").font(.headline)
                } footer: {
                    Text("Include the API prefix. steno appends audio/transcriptions or chat/completions.").settingsFooter()
                }
                if !message.isEmpty { SettingsMessage(message) }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            Divider()
            HStack {
                if app.settings.providers.contains(where: { $0.id == draft.id }) {
                    Button("Delete Provider", role: .destructive) { Task { await commit(delete: true) } }
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { await commit(delete: false) } }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .disabled(busy)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            guard draft.provider != nil else { return }
            do { hasKey = try await app.secrets.key(for: draft.id) != nil }
            catch { message = error.localizedDescription }
        }
    }

    private func commit(delete: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if delete {
                try await app.deleteProvider(id: draft.id)
            } else {
                let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                try await app.saveProvider(id: draft.id, name: name, baseURL: baseURL, key: value.isEmpty ? nil : value)
            }
            key = ""
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
