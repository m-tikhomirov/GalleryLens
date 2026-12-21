import AppKit
import Darwin
import Foundation
import Synchronization
import Testing
@testable import MediaIndex
@testable import GalleryLens

/// What a test's Delete did, in place of the Trash.
@MainActor private final class TrashLog {
    var moved: [String] = []
    var restored: [String] = []
}

/// A model on `items` whose Delete moves files into a log, each file still the one indexed.
@MainActor private func deleting(_ items: [MediaItem]) async throws -> (ViewerModel, TrashLog) {
    let m = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in blankImage() })
    let log = TrashLog()
    m.trashing.move = { url in
        log.moved.append(url.lastPathComponent)
        return URL(fileURLWithPath: "/Trash/" + url.lastPathComponent)
    }
    m.trashing.restore = { from, _ in log.restored.append(from.lastPathComponent) }
    m.trashing.matches = { _ in true }
    m.replace(items)
    try await settle(m)
    return (m, log)
}

@MainActor private func three() -> [MediaItem] {
    [file("a.jpg", hour: 1), file("b.heic", hour: 2, motion: 3), file("c.jpg", hour: 3)]
}

@Suite struct DeleteTests {
    /// A Live Photo's photo and video go to the Trash together; the item leaves at once and the one
    /// after it is selected. The Delete key does it in the gallery.
    @MainActor @Test func inTheGallery() async throws {
        let (m, log) = try await deleting(three())
        let live = try #require(m.filtered.first { $0.id == "b.heic" })
        m.select(live)
        #expect(m.trash(live) == .moved)
        #expect(log.moved == ["b.heic", "b.heic.mov"])
        try await settle(m)
        #expect(m.filtered.map(\.id) == ["a.jpg", "c.jpg"] && m.selectedID == "c.jpg")
        #expect(m.key(keyDown(51)))
        try await settle(m)
        #expect(m.filtered.map(\.id) == ["a.jpg"] && m.selectedID == "a.jpg" && log.moved.last == "c.jpg")
    }

    /// Held, Delete acts once: a repeat is taken and does nothing, in the gallery and on stage.
    @MainActor @Test func heldDeleteActsOnce() async throws {
        let (m, log) = try await deleting(three())
        m.select(try #require(m.filtered.first))
        #expect(m.key(keyDown(51, repeating: true)) && m.key(keyDown(117, repeating: true)))
        m.show(try #require(m.filtered.first { $0.id == "c.jpg" }))
        try await eventually { m.onStage }
        #expect(m.key(keyDown(51, repeating: true)))
        try await settle(m)
        #expect(log.moved.isEmpty && m.filtered.count == 3)
    }

    /// A pair is never split: when the video won't move, the photo is put back; when the photo
    /// won't, nothing moves. Either way the item stays. If the photo can't be put back either,
    /// the deletion is partial, and the item stays for the next scan to settle.
    @MainActor @Test func pairNeverSplit() async throws {
        let (m, log) = try await deleting(three())
        let live = try #require(m.filtered.first { $0.id == "b.heic" })
        m.trashing.move = { url in
            if url.pathExtension == "mov" { throw CocoaError(.fileWriteNoPermission) }
            log.moved.append(url.lastPathComponent)
            return URL(fileURLWithPath: "/Trash/" + url.lastPathComponent)
        }
        #expect(m.trash(live) == .refused)
        #expect(log.moved == ["b.heic"] && log.restored == ["b.heic"])

        log.moved = []
        log.restored = []
        m.trashing.move = { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(m.trash(live) == .refused && log.moved.isEmpty && log.restored.isEmpty)

        m.trashing.move = { url in
            if url.pathExtension == "mov" { throw CocoaError(.fileWriteNoPermission) }
            return URL(fileURLWithPath: "/Trash/" + url.lastPathComponent)
        }
        m.trashing.restore = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(m.trash(live) == .partial)
        try await settle(m)
        #expect(m.filtered.contains { $0.id == "b.heic" })
    }

    /// The video is checked again at its turn: replaced while the photo moved, it stays, and the
    /// photo is put back.
    @MainActor @Test func movieReplacedMidway() async throws {
        let (m, log) = try await deleting(three())
        let live = try #require(m.filtered.first { $0.id == "b.heic" })
        m.trashing.matches = { stamp in !(stamp.url.pathExtension == "mov" && log.moved.contains("b.heic")) }
        #expect(m.trash(live) == .refused)
        #expect(log.moved == ["b.heic"] && log.restored == ["b.heic"])
        try await settle(m)
        #expect(m.filtered.contains { $0.id == "b.heic" })
    }

    /// Nothing is deleted while a scan finds anything still changing, in any directory: a still
    /// and a movie may pair across directories by their identifier. Once it settles, Delete is back.
    @MainActor @Test func notWhileTheScanChanges() async throws {
        let (m, _) = try await deleting(three() + [file("other/d.jpg", hour: 4)])
        let b = try #require(m.filtered.first { $0.id == "b.heic" })
        let d = try #require(m.filtered.first { $0.id == "other/d.jpg" })
        m.adoptUnsettled([d.url.deletingLastPathComponent().path])
        #expect(!m.canDelete(b) && !m.canDelete(d) && m.trash(b) == .refused)
        m.adoptUnsettled([])
        #expect(m.canDelete(b) && m.canDelete(d))
    }

    /// Whether Delete is possible is observed: a notice that the scan is still changing disables
    /// it and its end enables it again, with the list unchanged; so does a sort, start to commit.
    @MainActor @Test func eligibilityIsObserved() async throws {
        let (m, _) = try await deleting(three())
        let a = try #require(m.filtered.first)
        func changes(_ change: () -> Void) -> Bool {
            let fired = Mutex(false)
            withObservationTracking { _ = m.canDelete(a) } onChange: { fired.withLock { $0 = true } }
            change()
            return fired.withLock { $0 }
        }
        #expect(changes { m.adoptUnsettled(["/elsewhere"]) } && !m.canDelete(a))
        #expect(changes { m.adoptUnsettled([]) } && m.canDelete(a))
        #expect(changes { m.replace(three() + (0...Arranger.offMainSort).map { file("z\($0).jpg", hour: 5) }) })
        #expect(!m.canDelete(a))
        let settled = Mutex(false)
        withObservationTracking { _ = m.canDelete(a) } onChange: { settled.withLock { $0 = true } }
        try await settle(m)
        #expect(settled.withLock { $0 } && m.canDelete(a))
    }

    /// A held key is asked about only on a key press: a menu chosen with the mouse is a mouse
    /// event, which has no repeat.
    @MainActor @Test func heldKeyOnlyForKeys() throws {
        #expect(isHeldKey(keyDown(51, repeating: true)) && !isHeldKey(keyDown(51)) && !isHeldKey(nil))
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(!isHeldKey(click))
    }

    /// Only the files indexed go: a file put at the same path since (a new inode), or a folder
    /// where a file was, is refused and nothing moves.
    @MainActor @Test func staleTargetRefused() async throws {
        let (m, log) = try await deleting(three())
        m.trashing.matches = { _ in false }
        #expect(m.trash(try #require(m.filtered.first)) == .refused && log.moved.isEmpty)

        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let photo = base.appending(path: "photo.jpg")
        try Data("first".utf8).write(to: photo)
        var info = stat()
        try #require(lstat(photo.path, &info) == 0)
        let stamp = FileStamp(url: photo, size: 5, modified: nil, created: nil, inode: UInt64(info.st_ino))
        #expect(Trashing.indexed(stamp))
        let package = FileStamp(url: photo, size: 5, modified: nil, created: nil, inode: UInt64(info.st_ino), isPackage: true)
        #expect(!Trashing.indexed(package))
        // Another file in its place, as Finder's Replace does; keep the first alive so its inode
        // can't be reused.
        try FileManager.default.moveItem(at: photo, to: base.appending(path: "kept.jpg"))
        try Data("second".utf8).write(to: photo)
        #expect(!Trashing.indexed(stamp))
        try FileManager.default.removeItem(at: photo)
        try FileManager.default.createDirectory(at: photo, withIntermediateDirectories: true)
        #expect(!Trashing.indexed(stamp))
    }

    /// Not while the list isn't final (a publication waiting for its sort), during a slideshow,
    /// under the shortcuts sheet, or for an item no longer the one shown under its id.
    @MainActor @Test func onlyWhenSettledAndUncovered() async throws {
        let (m, log) = try await deleting(three())
        let a = try #require(m.filtered.first)
        #expect(m.canDelete(a))
        // A list big enough to sort off the main actor: until it commits, nothing is final.
        m.replace(three() + (0...Arranger.offMainSort).map { file("z\($0).jpg", hour: 5) })
        #expect(m.arranging && !m.canDelete(a) && m.trash(a) == .refused)
        try await settle(m)
        #expect(m.canDelete(a))
        m.shortcuts = true
        #expect(!m.canDelete(a))
        m.shortcuts = false
        var changed = a.metadata
        changed.width = 640
        #expect(!m.canDelete(MediaItem(id: a.id, primary: MediaFile(stamp: a.primary.stamp, metadata: changed))))
        m.show(a)
        try await eventually { m.onStage }
        m.startSlideshow()
        try await eventually { m.slideshow != nil }
        #expect(!m.canDelete(a) && m.trash(a) == .refused)
        _ = m.key(keyDown(51))
        try await settle(m)
        m.endSlideshow()
        #expect(log.moved.isEmpty)
    }

    /// A scan begun before a delete, still listing the item's very files, doesn't bring it back,
    /// even after a second delete; once a scan confirms it's gone, it shows again if it's put back.
    @MainActor @Test func staleScanKeepsItOut() async throws {
        let (m, _) = try await deleting(three())
        #expect(m.trash(try #require(m.filtered.first { $0.id == "a.jpg" })) == .moved)
        try await settle(m)
        #expect(m.trash(try #require(m.filtered.first { $0.id == "b.heic" })) == .moved)
        try await settle(m)
        m.replace(three())
        try await settle(m)
        #expect(m.filtered.map(\.id) == ["c.jpg"])
        m.replace([file("c.jpg", hour: 3)])
        try await settle(m)
        m.replace(three())
        try await settle(m)
        #expect(m.filtered.map(\.id) == ["a.jpg", "b.heic", "c.jpg"])
    }

    /// Other files at a deleted item's path (replaced, or put back, which changes their status
    /// time: new stamps either way) show at once, with no scan confirming the delete first.
    @MainActor @Test func replacementShowsAtOnce() async throws {
        let (m, _) = try await deleting(three())
        #expect(m.trash(try #require(m.filtered.first { $0.id == "b.heic" })) == .moved)
        try await settle(m)
        m.replace([file("a.jpg", hour: 1), file("b.heic", hour: 2, size: 2_000, motion: 3), file("c.jpg", hour: 3)])
        try await settle(m)
        #expect(m.filtered.map(\.id) == ["a.jpg", "b.heic", "c.jpg"])
    }

    /// A scan caught between a pair's two moves lists the movie on its own, under its own id: it
    /// stays out too, until a scan without it; put back, it shows again.
    @MainActor @Test func pairsMovieAloneStaysOut() async throws {
        let (m, _) = try await deleting(three())
        let live = try #require(m.filtered.first { $0.id == "b.heic" })
        let movie = MediaItem(id: "b.heic.mov", primary: try #require(live.motion))
        #expect(m.trash(live) == .moved)
        try await settle(m)
        m.replace([file("a.jpg", hour: 1), movie, file("c.jpg", hour: 3)])
        try await settle(m)
        #expect(m.items.map(\.id).sorted() == ["a.jpg", "c.jpg"])
        m.replace([file("a.jpg", hour: 1), file("c.jpg", hour: 3)])
        try await settle(m)
        m.replace([file("a.jpg", hour: 1), movie, file("c.jpg", hour: 3)])
        try await settle(m)
        #expect(m.items.map(\.id).sorted() == ["a.jpg", "b.heic.mov", "c.jpg"])
    }

    /// An oversized package gets a new refresh token each rescan: a scan from before the delete
    /// still lists the same package, and it stays out; a package that really replaced it shows.
    @MainActor @Test func packageRescansKeepItOut() async throws {
        func package(_ stamp: FileStamp) -> MediaItem {
            MediaItem(id: "Big.pages", primary: MediaFile(stamp: stamp, metadata: Metadata(kind: .document)))
        }
        let original = FileStamp(url: URL(fileURLWithPath: "/private/tmp/sorts/Big.pages"), size: 1_000, modified: nil,
                                 created: nil, inode: 7, isPackage: true)
        let (m, _) = try await deleting(three() + [package(original.refreshed("scan 1"))])
        // Documents aren't in the gallery's section: the whole list is what counts.
        #expect(m.trash(try #require(m.items.first { $0.id == "Big.pages" })) == .moved)
        try await settle(m)
        m.replace(three() + [package(original.refreshed("scan 2"))])
        try await settle(m)
        #expect(!m.items.contains { $0.id == "Big.pages" })
        let replacement = FileStamp(url: original.url, size: 1_000, modified: nil, created: nil, inode: 8, isPackage: true)
        m.replace(three() + [package(replacement.refreshed("scan 3"))])
        try await settle(m)
        #expect(m.items.contains { $0.id == "Big.pages" })
    }

    /// On stage, Delete takes the open item and the stage moves on to the next one.
    @MainActor @Test func onStage() async throws {
        let (m, log) = try await deleting([file("a.jpg", hour: 1), file("b.jpg", hour: 2), file("c.jpg", hour: 3)])
        m.show(try #require(m.filtered.first { $0.id == "b.jpg" }))
        try await eventually { m.onStage }
        #expect(m.key(keyDown(51)))
        try await settle(m)
        #expect(log.moved == ["b.jpg"] && m.onStage && m.selectedID == "c.jpg")
    }

    @Test func keys() {
        #expect(Keystroke(keyDown(51)) == .delete && Keystroke(keyDown(117)) == .delete)
    }
}
