#if DEBUG
import AppKit
import MediaIndex

/// One run of the harness: the window's model, the checked output folder, and the environment
/// that picks the mode. What the modes share is here; each mode is an extension in its own file.
@MainActor struct HarnessRun {
    let model: ViewerModel
    let out: URL
    let environment: [String: String]

    func verify(_ output: URL) { SnapshotHarness.verify(output) }

    /// The gallery showing, as the harness reads it: its probe.
    var gallery: GalleryScroller? { model.gallery as? GalleryScroller }
    /// What's on screen, in the space tiles report their frames in; nothing before a gallery shows.
    var visibleRect: CGRect { gallery?.visibleRect ?? .zero }

    /// The window as it is now, written as <name>.png into the checked output folder
    /// atomically (a link planted under that name is replaced, never followed); an image
    /// that won't encode ends the run rather than leave a capture out.
    @MainActor func writePNG(_ name: String) throws {
        let file = try frame(name)
        guard let view = model.window?.contentView?.superview,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(4) }
        try data.write(to: file, options: .atomic)
    }

    /// Where a frame named `name` goes in the checked output folder; a name another frame of the
    /// run already has, case aside, ends the run rather than replace it.
    @MainActor func frame(_ name: String) throws -> URL {
        guard SnapshotHarness.claim(name) else { print("Frame name taken twice:", name); exit(17) }
        verify(out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        return out.appending(path: name + ".png")
    }
    /// The order's latest revision dealt by the gallery and its animation done, no sort
    /// pending; false if that takes over five seconds.
    @MainActor func dealt() async throws -> Bool {
        for _ in 0..<250 {
            // Its overlay cleared too: a Reduce Motion cross-fade keeps fading cards briefly.
            if !model.arranging, model.regroup.handledRevision == model.sortRevision, !model.regroup.active,
               model.regroup.cards.isEmpty, model.regroup.headers.isEmpty { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
    /// Subfolders when asked for, then the folder's final list committed and not empty;
    /// false if that takes over a minute.
    @MainActor func ready() async throws -> Bool {
        if environment["GALLERYLENS_RECURSIVE"] != nil, !model.recursive {
            model.toggleSubfolders()
            try await Task.sleep(for: .milliseconds(400))
        }
        for _ in 0..<1_200 where model.loading || model.arranging || model.items.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        return !model.loading && !model.arranging && !model.items.isEmpty
    }
    /// Subfolders, when the run asks for them (GALLERYLENS_RECURSIVE), read before it goes on;
    /// at most a minute.
    @MainActor func includeSubfolders() async throws {
        guard environment["GALLERYLENS_RECURSIVE"] != nil, !model.recursive else { return }
        model.toggleSubfolders()
        try await Task.sleep(for: .milliseconds(400))
        for _ in 0..<600 where model.loading { try await Task.sleep(for: .milliseconds(100)) }
    }
    /// The asked-for section committed, no sort pending; false after five seconds.
    @MainActor func showing(_ section: Filter) async throws -> Bool {
        for _ in 0..<250 where model.filter != section || model.arranging { try await Task.sleep(for: .milliseconds(20)) }
        return model.filter == section && !model.arranging
    }
    @MainActor func snap(_ name: String) async throws {
        try await Task.sleep(for: .milliseconds(1300))
        try writePNG(name)
        print(name, model.items.count)
    }
}
#endif
