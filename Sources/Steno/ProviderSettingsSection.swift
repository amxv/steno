import SwiftUI
import StenoCore

struct ProviderSettingsSection: View {
    @ObservedObject var app: AppModel
    @State private var editor: ProviderDraft?

    var body: some View {
        Section("Providers") {
            ForEach(app.settings.providers) { provider in
                HStack {
                    VStack(alignment: .leading) {
                        Text(provider.name)
                        Text(provider.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Edit…") { editor = ProviderDraft(provider) }
                }
            }
            Button("Add Provider…") { editor = ProviderDraft(nil) }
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
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.provider == nil ? "Add Provider" : "Edit Provider").font(.headline)
            Form {
                TextField("Name", text: $name)
                TextField("Base URL", text: $baseURL, prompt: Text("https://example.com/v1"))
                SecureField("API key", text: $key, prompt: Text(hasKey ? "Keep saved key" : "Enter API key"))
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            HStack {
                if app.settings.providers.contains(where: { $0.id == draft.id }) {
                    Button("Delete Provider", role: .destructive) { Task { await commit(delete: true) } }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { await commit(delete: false) } }.keyboardShortcut(.defaultAction)
            }
        }
        .disabled(busy)
        .padding(20).frame(width: 460)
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
