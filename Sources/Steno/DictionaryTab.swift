import SwiftUI
import StenoCore

final class SettingsNavigation: ObservableObject {
    @Published var tab = SettingsTab.general
    @Published var dictionaryDraft: DictionaryEntry?

    func addWord() {
        tab = .dictionary
        dictionaryDraft = DictionaryEntry()
    }
}

struct DictionaryTab: View {
    @ObservedObject var app: AppModel
    @ObservedObject var navigation: SettingsNavigation
    @State private var selection: UUID?
    @State private var errorMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Words steno should always spell your way. Each entry fixes its sound-alikes on every transcript, even with cleanup off, and guides cleanup toward the term.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                List(app.entries, selection: $selection) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.term)
                        Spacer(minLength: 16)
                        Text(entry.soundsLike.isEmpty ? "No sound-alikes" : entry.soundsLike.joined(separator: ", "))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                    .padding(.vertical, 2)
                    .tag(entry.id)
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first {
                        Button("Edit…") { edit(id) }
                        Button("Delete", role: .destructive) { delete(id) }
                    }
                } primaryAction: { ids in
                    if let id = ids.first { edit(id) }
                }
                .overlay {
                    if app.entries.isEmpty {
                        ContentUnavailableView {
                            Label("No Words", systemImage: "character.book.closed")
                        } description: {
                            Text("Add names, jargon and product terms you use often.")
                        } actions: {
                            Button("Add Word…") { navigation.addWord() }
                        }
                    }
                }
                HStack(spacing: 0) {
                    Button { navigation.addWord() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                        .help("Add Word")
                    Divider().frame(height: 16)
                    Button { if let selection { delete(selection) } } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                        .help("Delete Word")
                        .disabled(selection == nil)
                    Spacer()
                    Button("Edit…") { if let selection { edit(selection) } }
                        .disabled(selection == nil)
                        .padding(.trailing, 4)
                }
                .buttonStyle(.borderless)
                .padding(4)
                .background(.background.secondary)
                .overlay(alignment: .top) { Divider() }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator))
            if !errorMessage.isEmpty { SettingsMessage(errorMessage) }
        }
        .padding(20)
        .sheet(item: $navigation.dictionaryDraft) { entry in
            DictionaryEditor(app: app, entry: entry)
        }
    }

    private func edit(_ id: UUID) {
        navigation.dictionaryDraft = app.entries.first { $0.id == id }
    }

    private func delete(_ id: UUID) {
        do {
            try app.updateDictionary { $0.removeAll { $0.id == id } }
            if selection == id { selection = nil }
            errorMessage = ""
        } catch { errorMessage = error.localizedDescription }
    }
}

/// Adds or edits one word, as a sheet in the Dictionary pane or in its own Add Word window.
struct DictionaryEditor: View {
    @ObservedObject var app: AppModel
    let entry: DictionaryEntry
    /// Closes the editor's own window; nil dismisses the sheet.
    var close: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var term: String
    @State private var variants: String
    @State private var errorMessage = ""
    @FocusState private var editingTerm: Bool

    init(app: AppModel, entry: DictionaryEntry, close: (() -> Void)? = nil) {
        self.app = app
        self.entry = entry
        self.close = close
        _term = State(initialValue: entry.term)
        _variants = State(initialValue: entry.soundsLike.joined(separator: "\n"))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Correct spelling", text: $term, prompt: Text("Quorvex")).focused($editingTerm)
                } header: {
                    // A window shows the title in its title bar.
                    if close == nil { Text(entry.term.isEmpty ? "Add Word" : "Edit Word").font(.headline) }
                }
                Section {
                    TextEditor(text: $variants)
                        .font(.body)
                        .frame(height: 72)
                        .scrollContentBackground(.hidden)
                } header: {
                    Text("Sounds like")
                } footer: {
                    Text("One per line, as the transcript spells it, for example “core vex”.").settingsFooter()
                }
                if !errorMessage.isEmpty { SettingsMessage(errorMessage) }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { finish() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { editingTerm = true }
    }

    private func save() {
        let soundsLike = variants.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let value = DictionaryEntry(id: entry.id, term: term.trimmingCharacters(in: .whitespacesAndNewlines),
                                    soundsLike: soundsLike)
        do {
            try app.updateDictionary { entries in
                if let i = entries.firstIndex(where: { $0.id == value.id }) { entries[i] = value }
                else { entries.append(value) }
            }
            finish()
        } catch { errorMessage = error.localizedDescription }
    }

    private func finish() {
        if let close { close() } else { dismiss() }
    }
}
