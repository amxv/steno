import AppKit
import OSLog
import StenoCore

final class HistoryMenu: NSObject {
    let menu = NSMenu(title: "Recent")
    private let store: HistoryStore
    private let hud = HUDController()
    private let queue = DispatchQueue(label: "com.amxv.steno.history", qos: .utility)
    private let log = Logger(subsystem: "com.amxv.steno", category: "history")

    init(store: HistoryStore) {
        self.store = store
        super.init()
        menu.autoenablesItems = false
        update { try $0.load() }
    }

    func append(_ entry: HistoryEntry) {
        update { try $0.append(entry) }
    }

    func finishPendingWrites() { queue.sync {} }

    private func update(_ operation: @escaping @Sendable (HistoryStore) throws -> [HistoryEntry]) {
        // Reads, appends and clears execute in menu/delivery order, off the main actor.
        queue.async { [store] in
            do {
                let entries = try operation(store)
                DispatchQueue.main.async { self.render(entries: entries) }
            } catch {
                let message = (error as? HistoryStore.HistoryError)?.localizedDescription ?? "Could not access history."
                DispatchQueue.main.async {
                    self.log.error("History operation failed")
                    self.render(error: message)
                }
            }
        }
    }

    private func render(entries: [HistoryEntry] = [], error: String? = nil) {
        menu.removeAllItems()
        if entries.isEmpty {
            menu.addItem(withTitle: error ?? "No recent transcripts", action: nil, keyEquivalent: "").isEnabled = false
        }
        for entry in entries.prefix(10) {
            let time = entry.createdAt.formatted(date: .omitted, time: .shortened)
            let item = menu.addItem(withTitle: "\(time)  \(entry.preview)", action: #selector(copyEntry(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.text
        }
        menu.addItem(.separator())
        let clear = menu.addItem(withTitle: "Clear History", action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = !entries.isEmpty
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(text, forType: .string)
        hud.show(copied ? .toast("Copied to clipboard") : .error("Could not write to the clipboard."))
    }

    @objc private func clearHistory() {
        update {
            try $0.clear()
            return []
        }
    }
}
