import AppKit
import MediaIndex
import SwiftUI
import UniformTypeIdentifiers

extension ViewerModel {
    func reveal(_ item: MediaItem) { NSWorkspace.shared.activateFileViewerSelecting(item.urls) }

    func copyFiles(_ item: MediaItem, to board: NSPasteboard = .general) {
        board.clearContents()
        board.writeObjects(item.urls as [NSURL])
    }

    func share(_ item: MediaItem) {
        guard let view = window?.contentView else { return }
        let picker = NSSharingServicePicker(items: item.urls)
        sharing = picker
        picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1),
                    of: view, preferredEdge: .maxY)
    }

    func maps(_ item: MediaItem) {
        guard let c = item.metadata.coordinates,
              let url = URL(string: "maps://?ll=\(c.latitude),\(c.longitude)&q=\(c.latitude),\(c.longitude)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// I. Hides Info where it shows on the open deck; otherwise shows it, always through
    /// info(_:), which pins the section, so a rescan can't take the item being read away.
    func toggleInfo() {
        guard let selected else { return }
        if onStage, !zoom.active, slideshow == nil, !fullScreen, preferences.info { preferences.info = false }
        else { info(selected) }
    }

    func info(_ item: MediaItem) {
        // The item is still opening: Info shows with it.
        if opening == item.id {
            preferences.info = true
            return
        }
        // An explicit Info outranks a show still waiting to start.
        queuedShow?.cancel()
        queuedShow = nil
        if slideshow != nil { endSlideshow() }
        leaveFullScreen()
        pin(item)
        // The pin can commit a pending publication at once: open the item as the list now has
        // it; still sorting, Info waits for it; gone, nothing opens.
        if !onStage || selected != item {
            switch reach(item) {
            case .shown: break
            case .queued:
                preferences.info = true
                return
            case .gone: return
            }
        }
        if zoom.active { fit() }
        preferences.info = true
    }

    func openWith(_ item: MediaItem) {
        // A harness run, unseen, shows nothing the person would have to dismiss.
        guard Launch.snapshots == nil else {
            print("Open With: no panel in a harness run")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.begin { response in
            if response == .OK, let app = panel.url {
                NSWorkspace.shared.open([item.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
    }

    enum Deletion: Equatable {
        /// Every file of the item is in the Trash.
        case moved
        /// Nothing moved: the item can't be deleted now, a file isn't the one shown any more, or
        /// the Trash refused (and anything already moved was put back).
        case refused
        /// Some files are in the Trash and couldn't be put back; the person is told.
        case partial
    }

    /// Moves an item's files to the Trash, a Live Photo's photo and video together, and takes it
    /// out of the gallery at once: the item after it takes its place, on stage too if it was
    /// open. Only when `canDelete` allows it, and only files still the ones indexed (another file
    /// put at the same path stays). A pair is never split: if one file won't move, the other is
    /// put back.
    @discardableResult
    func trash(_ item: MediaItem) -> Deletion {
        let files = [item.primary] + (item.motion.map { [$0] } ?? [])
        // Never in a harness run, on fixtures.
        guard Launch.snapshots == nil, canDelete(item), files.allSatisfy({ trashing.matches($0.stamp) }) else {
            NSSound.beep()
            return .refused
        }
        var moved: [(from: URL, to: URL?)] = []
        for file in files {
            do {
                // Again at its turn: the video may have been replaced while the photo moved.
                guard trashing.matches(file.stamp) else { throw CocoaError(.fileNoSuchFile) }
                moved.append((file.url, try trashing.move(file.url)))
            } catch {
                let stranded = moved.filter { move in
                    guard let trashed = move.to else { return true }
                    return (try? trashing.restore(trashed, move.from)) == nil
                }
                NSSound.beep()
                guard stranded.isEmpty else {
                    reportPartialDeletion(stranded.map { $0.from.lastPathComponent })
                    return .partial
                }
                return .refused
            }
        }
        dropTrashed(item)
        return .moved
    }

    private func reportPartialDeletion(_ names: [String]) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Part of this item is in the Trash"
        alert.informativeText = "\(names.formatted(.list(type: .and))) went to the Trash, but the rest couldn't, and it couldn't be put back. Use Put Back in the Trash to restore it."
        alert.beginSheetModal(for: window)
    }

    func openFolder() { Router.shared.choose(at: error == .denied ? refused : nil) }
    func open(_ url: URL) { Router.shared.route(url) }
}
