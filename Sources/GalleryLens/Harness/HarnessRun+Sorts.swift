#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    // GALLERYLENS_SORTS=1: every order the folder offers, a deal caught mid-flight from a
    // selection mid-gallery, and the switch pinned in the title row at 860 × 600.
    func sorts() async throws {
        // Subfolders (for Folder) and a section (Videos, Live or Music for Length) first,
        // so every order can show.
        try await includeSubfolders()
        if let name = environment["GALLERYLENS_SECTION"], let asked = Filter(rawValue: name) {
            model.setFilter(asked)
            guard try await showing(asked) else { print("Section not committed"); exit(11) }
        }
        let available = SortOrder.allCases.filter { $0.available(in: model.filter, recursive: model.recursive) }
        print("Orders", available.map(\.rawValue).joined(separator: " "))
        // Mid-flight frames: written at once, the same safe way as snap().
        @MainActor func capture(_ name: String) throws { try writePNG(name) }
        for order in available {
            model.setSort(order)
            guard try await dealt() else { print("Not dealt", order.rawValue); exit(9) }
            try await snap("sort-" + order.rawValue)
            print("Sorted", order.rawValue, model.sort.ascending ? "up" : "down", "groups", model.sections.count)
        }
        model.setSort(.date)
        try await Task.sleep(for: .milliseconds(1200))
        if let middle = model.filtered.dropFirst(model.filtered.count / 2).first {
            model.select(middle, scroll: true)
            try await Task.sleep(for: .milliseconds(1200))
        }
        model.setSort(.name)
        for (label, wait) in [("deal-1", 140), ("deal-2", 160), ("deal-3", 250), ("deal-4", 600)] {
            try await Task.sleep(for: .milliseconds(wait))
            try capture(label)
        }
        print("Deal cards", model.regroup.cards.count, "active", model.regroup.active)
        // At 860 × 600, with four recents: the pinned capsule steps aside while the folder chip is
        // open over the middle, and comes back when it folds.
        model.window?.setContentSize(CGSize(width: 860, height: 600))
        let recents = (1...4).map { out.appending(path: "Recent folder \($0)", directoryHint: .isDirectory) }
        for url in recents { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        model.preferences.show(recents: recents)
        try await snap("pinned-narrow")
        print("Pinned", model.sortPinned)
        guard model.sortPinned else { exit(12) }
        model.debugChipOpen = true
        try await snap("pinned-chip-open")
        print("Chip open", model.folderChipOpen, "pinned", model.sortPinned)
        guard model.folderChipOpen, model.sortPinned else { exit(12) }
        model.debugChipOpen = false
        try await snap("pinned-chip-folded")
        print("Chip folded", !model.folderChipOpen, "pinned", model.sortPinned)
        guard !model.folderChipOpen, model.sortPinned else { exit(12) }
        NSApp.terminate(nil)
        return
    }
}
#endif
