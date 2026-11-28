import Foundation
import StenoCore

/// Reloads the dictionary and settings when another process saves them, such as
/// `steno dictionary add` or `steno instructions append`. Saves are atomic renames
/// into the support folder, so the folder, not each file, is watched.
final class SupportFolderWatcher {
    private let watcher: FolderWatcher?

    init(model: AppModel) {
        let folder = model.dictionaryStore.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        watcher = FolderWatcher(folder: folder) { [weak model] in
            MainActor.assumeIsolated {
                model?.reloadDictionary()
                model?.reloadSettings()
            }
        }
        // Catch a save that landed between the model's load and the watch starting.
        model.reloadDictionary()
        model.reloadSettings()
    }

    func stop() { watcher?.stop() }
}
