import Foundation
import StenoCore

/// Reloads the dictionary when another process saves it. Saves are atomic
/// renames into the support folder, so the folder, not the file, is watched.
final class DictionaryWatcher {
    private let watcher: FolderWatcher?

    init(model: AppModel) {
        let folder = model.dictionaryStore.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        watcher = FolderWatcher(folder: folder) { [weak model] in
            MainActor.assumeIsolated { model?.reloadDictionary() }
        }
        // Catch a save that landed between the model's load and the watch starting.
        model.reloadDictionary()
    }

    func stop() { watcher?.stop() }
}
