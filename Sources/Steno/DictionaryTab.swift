import SwiftUI
import StenoCore

enum SettingsTab { case general, models, dictionary }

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
        VStack(alignment: .leading) {
            List(app.entries, selection: $selection) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.term)
                    if !entry.soundsLike.isEmpty {
                        Text(entry.soundsLike.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tag(entry.id)
            }
            .overlay {
                if app.entries.isEmpty {
                    ContentUnavailableView("No dictionary entries", systemImage: "character.book.closed")
                }
            }
            HStack {
                Button("Add Word…") { navigation.addWord() }
                Button("Edit…") { navigation.dictionaryDraft = app.entries.first { $0.id == selection } }
                    .disabled(selection == nil)
                Button("Delete") {
                    do {
                        try app.updateDictionary { $0.removeAll { $0.id == selection } }
                        selection = nil
                        errorMessage = ""
                    } catch { errorMessage = error.localizedDescription }
                }
                .disabled(selection == nil)
            }
            if !errorMessage.isEmpty { Text(errorMessage) }
        }
        .padding()
        .sheet(item: $navigation.dictionaryDraft) { entry in
            DictionaryEditor(app: app, entry: entry)
        }
    }
}

private struct DictionaryEditor: View {
    @ObservedObject var app: AppModel
    let entry: DictionaryEntry
    @Environment(\.dismiss) private var dismiss
    @State private var term: String
    @State private var variants: String
    @State private var errorMessage = ""
    @FocusState private var editingTerm: Bool

    init(app: AppModel, entry: DictionaryEntry) {
        self.app = app
        self.entry = entry
        _term = State(initialValue: entry.term)
        _variants = State(initialValue: entry.soundsLike.joined(separator: "\n"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.term.isEmpty ? "Add Word" : "Edit Word").font(.headline)
            LabeledContent("Correct spelling") {
                TextField("Term", text: $term).labelsHidden().focused($editingTerm)
            }
            Text("Sounds like (one per line)")
            TextEditor(text: $variants).frame(height: 80).border(.separator)
            if !errorMessage.isEmpty { Text(errorMessage) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 420)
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
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
