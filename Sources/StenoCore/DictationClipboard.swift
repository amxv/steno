import AppKit
import Synchronization

/// A posted Command-V is asynchronous. Wait for a reader before changing the clipboard.
private final class TranscriptProvider: NSObject, NSPasteboardItemDataProvider {
    let text: String
    let requested = Atomic(false)

    init(_ text: String) { self.text = text }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if item.setString(text, forType: type) { requested.store(true, ordering: .releasing) }
    }
}

@MainActor public enum DictationClipboard {
    public enum Result: Equatable, Sendable {
        case copied, changed, unread, writeFailed, saveFailed
    }

    public static func copyPath(_ path: String, afterPasting text: String, to board: NSPasteboard,
                                postPaste: (() -> Void)?) async throws -> Result {
        try Task.checkCancellation()
        if let postPaste {
            let provider = TranscriptProvider(text)
            let item = NSPasteboardItem()
            // Ask clipboard managers to ignore this intermediate text.
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            guard item.setDataProvider(provider, forTypes: [.string]) else { return .writeFailed }
            board.clearContents()
            guard board.writeObjects([item]) else { return .writeFailed }
            let change = board.changeCount
            postPaste()
            // A clipboard observer can also request the text. Give the destination
            // time to handle the event even if the first request was immediate.
            let deadline = ContinuousClock.now + .seconds(2)
            try await Task.sleep(for: .milliseconds(200))
            while !provider.requested.load(ordering: .acquiring) {
                guard board.changeCount == change else { return .changed }
                guard ContinuousClock.now < deadline else { return .unread }
                try await Task.sleep(for: .milliseconds(25))
            }
            guard board.changeCount == change else { return .changed }
        }
        try Task.checkCancellation()
        board.clearContents()
        return board.setString(path, forType: .string) ? .copied : .writeFailed
    }
}
