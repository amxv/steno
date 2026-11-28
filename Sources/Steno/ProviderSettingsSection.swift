import SwiftUI
import StenoCore

struct ProviderSettingsSection: View {
    @ObservedObject var app: AppModel
    @State private var editor: ProviderDraft?
    @State private var keyless: Set<String> = []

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
                        Text(provider.kind == .anthropic ? "Anthropic Messages API, cleanup only" : provider.baseURL.absoluteString).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if keyless.contains(provider.id) {
                        Text("No API key").font(.callout).foregroundStyle(.orange)
                    }
                    Button("Edit…") { editor = ProviderDraft(provider) }
                }
            }
        } header: {
            Text("Providers")
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text("API keys are stored in your login Keychain.").settingsFooter()
                if !app.settings.providers.contains(where: { $0.id == Provider.anthropic.id }) {
                    Button("Add Anthropic…") { editor = ProviderDraft(Provider.anthropic, isNew: true) }
                }
                Button("Add Provider…") { editor = ProviderDraft(nil) }
            }
        }
        .sheet(item: $editor) { draft in ProviderEditor(app: app, draft: draft) }
        .task(id: editor == nil ? app.settings.providers.map(\.id) : []) {
            var missing = Set<String>()
            for provider in app.settings.providers where ((try? await app.secrets.key(for: provider.id)) ?? nil) == nil {
                missing.insert(provider.id)
            }
            keyless = missing
        }
    }
}

private struct ProviderDraft: Identifiable {
    let id: String
    let provider: Provider?
    let kind: ProviderKind
    let isNew: Bool
    /// `provider` prefills the editor; with `isNew` it is a template that isn't saved yet.
    init(_ provider: Provider?, isNew: Bool = false) {
        self.provider = provider
        self.isNew = provider == nil || isNew
        kind = provider?.kind ?? .openAI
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
                    TextField("Name", text: $name, prompt: Text(draft.kind == .anthropic ? "Anthropic" : "DeepInfra"))
                    TextField("Base URL", text: $baseURL, prompt: Text("https://example.com/v1"))
                    SecureField("API key", text: $key, prompt: Text(hasKey ? "Keep saved key" : "Enter API key"))
                } header: {
                    Text(draft.isNew ? "Add Provider" : "Edit Provider").font(.headline)
                } footer: {
                    Text(draft.kind == .anthropic ? "Anthropic is used for cleanup. steno appends messages to the base URL."
                         : "Include the API prefix. steno appends audio/transcriptions or chat/completions.").settingsFooter()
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
            guard !draft.isNew else { return }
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
                try await app.saveProvider(id: draft.id, name: name, baseURL: baseURL, kind: draft.kind,
                                           key: value.isEmpty ? nil : value)
            }
            key = ""
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
