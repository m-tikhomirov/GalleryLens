#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    // GALLERYLENS_ACCESS=grant|reopen, in a sandboxed bundle (scripts/sandbox-check.sh), two
    // launches in turn:
    // - grant: the folder, opened as Finder opens one and so readable, is read and remembered,
    //   with its bookmark, in a defaults suite of the check's own;
    // - reopen, a later launch given no folder. Each read is a model of its own, gone with its
    //   access before the next: the folder refused without its bookmark; the folder inside it
    //   read through that bookmark alone; the folder refused again, its access gone with the
    //   model; a folder inside closed by its permissions, failing while its model lives, the
    //   folder refused meanwhile; then the folder read through its bookmark.
    // Prints "Access <step> passed" and ends the run, or "Access failure: …" and exits 1.
    func access(_ step: String) async throws {
        let suite = UserDefaults(suiteName: "com.mtikhomirov.gallerylens.access-check")!
        guard FolderAccess.sandboxed else { failAccess("not sandboxed") }
        switch step {
        case "grant":
            guard let folder = model.folder, try await ready() else { failAccess("the opened folder wasn't read") }
            suite.removeObject(forKey: "bookmarks")
            Preferences(defaults: suite, ephemeral: false).remember(folder)
            print("Access grant passed:", folder.lastPathComponent, model.items.count, "items, remembered")
        case "reopen":
            let preferences = Preferences(defaults: suite, ephemeral: false)
            guard model.folder == nil, let folder = preferences.recents.first else { failAccess("no recent folder") }
            let refused = try await read(folder, preferences: Preferences(ephemeral: true))
            guard refused.error == .denied, refused.refused == OpenRequest(folder).folder.path else {
                failAccess("without its bookmark the folder gave \(String(describing: refused.error))")
            }
            let inside = try await read(folder.appending(path: "Nested", directoryHint: .isDirectory), preferences: preferences)
            guard inside.error == nil, inside.items > 0 else {
                failAccess("the folder inside gave \(String(describing: inside.error)), \(inside.items) items")
            }
            let again = try await read(folder, preferences: Preferences(ephemeral: true))
            guard again.error == .denied else {
                failAccess("the access outlived its model: the folder gave \(String(describing: again.error))")
            }
            // Writing, as Delete needs it: refused without the bookmark.
            guard !(try rename(in: folder)) else { failAccess("a file was renamed without the bookmark") }
            // A folder inside that its own permissions close (mode 000, set by the script): the
            // access is taken for it, and goes with the failure while its model lives on, so the
            // folder is refused to another meanwhile.
            var failed: ViewerModel? = try await open(folder.appending(path: "Locked", directoryHint: .isDirectory),
                                                      preferences: preferences)
            let meanwhile = try await read(folder, preferences: Preferences(ephemeral: true))
            guard failed?.error == .denied, meanwhile.error == .denied else {
                failAccess("a failed folder kept its access: it gave \(String(describing: failed?.error)), the folder then \(String(describing: meanwhile.error))")
            }
            try await release(&failed)
            let opened = try await read(folder, preferences: preferences)
            guard opened.error == nil, opened.items > 0 else {
                failAccess("with its bookmark the folder gave \(String(describing: opened.error)), \(opened.items) items")
            }
            // And allowed through it.
            let written = try withExtendedLifetime(preferences.access(to: folder)) { grant in
                try grant != nil && rename(in: folder)
            }
            guard written else { failAccess("no file could be renamed through the bookmark") }
            print("Access reopen passed: refused without the bookmark;", inside.items, "inside through it;",
                  "refused again once released, and while a failed folder's model lives;", opened.items, "items with it;",
                  "writing refused without it and allowed through it")
        default:
            failAccess("unknown step \(step)")
        }
        NSApp.terminate(nil)
    }

    private struct Outcome {
        let error: FolderError?
        let items: Int
        let refused: String?
    }

    /// What a model of its own read from `folder`, once it has gone with any access it held.
    private func read(_ folder: URL, preferences: Preferences) async throws -> Outcome {
        var reader: ViewerModel? = try await open(folder, preferences: preferences)
        let outcome = Outcome(error: reader?.error, items: reader?.items.count ?? 0, refused: reader?.refused?.path)
        try await release(&reader)
        return outcome
    }

    /// A model of its own, without a window, given `folder`, once it has read it or failed: at
    /// most thirty seconds.
    private func open(_ folder: URL, preferences: Preferences) async throws -> ViewerModel {
        let reader = ViewerModel(preferences: preferences)
        reader.receive(OpenRequest(folder))
        for _ in 0..<300 where reader.error == nil && (reader.loading || reader.items.isEmpty) {
            try await Task.sleep(for: .milliseconds(100))
        }
        reader.stop()
        return reader
    }

    /// Lets a model go and waits until it's gone, with any access it held: at most ten seconds.
    private func release(_ reader: inout ViewerModel?) async throws {
        weak let released = reader
        reader = nil
        for _ in 0..<100 where released != nil { try await Task.sleep(for: .milliseconds(100)) }
        guard released == nil else { failAccess("a model was never released") }
    }

    /// Whether a file in `folder` could be renamed and back: the write access Delete needs, without
    /// sending anything to the Trash.
    private func rename(in folder: URL) throws -> Bool {
        let file = folder.appending(path: "still1.jpg"), renamed = folder.appending(path: "still1 renamed.jpg")
        guard (try? FileManager.default.moveItem(at: file, to: renamed)) != nil else { return false }
        try FileManager.default.moveItem(at: renamed, to: file)
        return true
    }

    private func failAccess(_ reason: String) -> Never {
        print("Access failure:", reason)
        exit(1)
    }
}
#endif
