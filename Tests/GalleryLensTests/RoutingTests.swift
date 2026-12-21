import AppKit
import CoreGraphics
import Foundation
import Observation
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex
@testable import GalleryLens

@Suite struct RoutingTests {
    @MainActor @Test func routing() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let sub = base.appending(path: "nested")
        let photo = base.appending(path: "item.jpg")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data().write(to: photo)
        let preferences = Preferences(ephemeral: true)
        let router = Router()
        router.route(photo)
        let a = ViewerModel(preferences: preferences)
        let b = ViewerModel(preferences: preferences)
        defer { router.unregister(a); router.unregister(b) }
        var opened = [URL]()
        router.create = { opened.append($0) }
        router.register(a, initial: nil)
        #expect(a.folder?.path == OpenRequest(base).folder.path)
        #expect(OpenRequest(photo).file?.lastPathComponent == "item.jpg")
        router.route(base)
        #expect(opened.isEmpty)
        router.route(sub)
        router.route(sub)
        #expect(opened.count == 1)
        router.register(b, initial: sub)
        router.route(sub)
        #expect(router.windows.count == 2 && opened.count == 1)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(defaults: defaults, ephemeral: false).remember(base)
        let resolved = Preferences(defaults: defaults, ephemeral: false).recents
        #expect(resolved.first?.lastPathComponent == base.lastPathComponent)
    }

    /// Recents keep a bookmark each, newest first and ten at most, and read back in order; a
    /// plain bookmark, as builds before the sandbox saved, still resolves; a folder gone is
    /// dropped. A refused folder is kept for Open Folder… until the next folder starts.
    @MainActor @Test func recentBookmarks() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let folders = (0..<12).map { base.appending(path: "f\($0)") }
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer {
            chmod(folders[5].path, 0o700)
            try? FileManager.default.removeItem(at: base)
        }
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let names = { (preferences: Preferences) in preferences.recents.map(\.lastPathComponent) }
        let first = Preferences(defaults: defaults, ephemeral: false)
        for folder in folders { first.remember(folder) }
        first.remember(folders[3])
        let expected = ["f3", "f11", "f10", "f9", "f8", "f7", "f6", "f5", "f4", "f2"]
        #expect(names(first) == expected)
        #expect((defaults.array(forKey: "bookmarks") as? [Data])?.count == 10)
        #expect(names(Preferences(defaults: defaults, ephemeral: false)) == expected)
        #expect(first.access(to: base) == nil)
        defaults.set([try folders[0].bookmarkData()], forKey: "bookmarks")
        #expect(names(Preferences(defaults: defaults, ephemeral: false)) == ["f0"])
        try FileManager.default.removeItem(at: folders[0])
        #expect(Preferences(defaults: defaults, ephemeral: false).recents.isEmpty)
        #expect((defaults.array(forKey: "bookmarks") as? [Data])?.isEmpty == true)

        guard geteuid() != 0 else { return }
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        defer { model.stop() }
        try #require(chmod(folders[5].path, 0) == 0)
        model.receive(OpenRequest(folders[5]))
        try await eventually { model.error != nil }
        #expect(model.error == .denied && model.refused?.lastPathComponent == "f5")
        model.receive(OpenRequest(folders[6]))
        #expect(model.error == nil && model.refused == nil)
    }

    /// A folder is one recent however it's spelled (/private/var/… or /var/…), so it never takes
    /// two of the ten places; a bookmark gone stale (its folder moved) is renewed, and kept, as
    /// the recents load.
    @MainActor @Test func recentIdentity() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let folders = (0..<10).map { base.appending(path: "f\($0)") }
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: base) }
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = { defaults.array(forKey: "bookmarks") as? [Data] ?? [] }
        let first = Preferences(defaults: defaults, ephemeral: false)
        for folder in folders { first.remember(folder) }
        let other = URL(fileURLWithPath: "/private" + folders[0].path(percentEncoded: false))
        let alias = folders[0].path.hasPrefix("/private/") ? URL(fileURLWithPath: String(folders[0].path.dropFirst(8))) : other
        try #require(alias.path != folders[0].path && FileManager.default.fileExists(atPath: alias.path))
        first.remember(alias)
        let expected = ["f0", "f9", "f8", "f7", "f6", "f5", "f4", "f3", "f2", "f1"]
        #expect(first.recents.map(\.lastPathComponent) == expected && saved().count == 10)
        let reloaded = Preferences(defaults: defaults, ephemeral: false)
        #expect(reloaded.recents.map(\.lastPathComponent) == expected)
        reloaded.remember(folders[0])
        #expect(reloaded.recents.map(\.lastPathComponent) == expected && saved().count == 10)

        // Moved while the recents are loaded: opening another recent keeps its bookmark. A new
        // folder made at its old path takes its bookmark (macOS resolves a bookmark by its path
        // first), so opening that folder takes that place and costs no other. Opening the moved
        // one under its new name is then an eleventh folder, and the oldest goes.
        let moved = base.appending(path: "moved")
        try FileManager.default.moveItem(at: folders[9], to: moved)
        reloaded.remember(folders[3])
        #expect(saved().count == 10)
        try FileManager.default.createDirectory(at: folders[9], withIntermediateDirectories: true)
        reloaded.remember(folders[9])
        let targets = saved().compactMap { FolderAccess.resolve($0)?.url.lastPathComponent }
        #expect(targets == ["f9", "f3", "f0", "f8", "f7", "f6", "f5", "f4", "f2", "f1"])
        reloaded.remember(moved)
        let afterMove = ["moved", "f9", "f3", "f0", "f8", "f7", "f6", "f5", "f4", "f2"]
        #expect(reloaded.recents.map(\.lastPathComponent) == afterMove && saved().count == 10)
        #expect(Preferences(defaults: defaults, ephemeral: false).recents.map(\.lastPathComponent) == afterMove)
        // Moved between launches: the next launch finds it, renews its bookmark and keeps that.
        let before = saved()
        try FileManager.default.moveItem(at: folders[8], to: base.appending(path: "moved again"))
        let next = Preferences(defaults: defaults, ephemeral: false)
        #expect(next.recents.map(\.lastPathComponent)[4] == "moved again")
        #expect(saved().count == 10 && saved()[4] != before[4])
        var stale = false
        _ = try URL(resolvingBookmarkData: saved()[4], options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        #expect(!stale)
    }

    /// A folder on a drive that goes away leaves the menu but keeps its place and bookmark, at
    /// launch or while the recents are loaded, with another drive mounted where it was and a
    /// folder of the same name opened on it; each drive's folder is back with its drive, in the
    /// loaded recents as soon as it's mounted. Ten newer folders push it out, as any recent.
    @MainActor @Test func unpluggedDrive() async throws {
        // Under the package's .build, a path with no /private alias: a bookmark records the very
        // path a folder found there is known by.
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let base = package.appending(path: ".build/test-drives/\(UUID().uuidString)")
        let drive = base.appending(path: "drive.dmg"), stranger = base.appending(path: "stranger.dmg")
        let mount = base.appending(path: "mount")
        let locals = (0..<11).map { base.appending(path: "local\($0)") }
        for folder in [mount] + locals { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: base)
        }
        // hdiutil is waited for off the main actor, which the other tests running alongside need.
        func hdiutil(_ arguments: String...) async throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = arguments
            return try await withCheckedThrowingContinuation { done in
                process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
                do { try process.run() } catch { done.resume(throwing: error) }
            }
        }
        let attach = { (image: URL) in
            try #require(try await hdiutil("attach", "-quiet", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        }
        let detach = { try #require(try await hdiutil("detach", "-quiet", "-force", mount.path) == 0) }
        for image in [drive, stranger] {
            try #require(try await hdiutil("create", "-quiet", "-size", "4m", "-fs", "HFS+", "-volname", "Camera", image.path) == 0)
        }
        let photos = mount.appending(path: "Photos")
        try await attach(drive)
        do {
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            let saved = { (defaults.array(forKey: "bookmarks") as? [Data] ?? []).count }
            let names = { (preferences: Preferences) in preferences.recents.map(\.lastPathComponent) }
            let load = { Preferences(defaults: defaults, ephemeral: false) }
            let first = load()
            first.remember(photos)
            first.remember(locals[0])
            // Swapped for another drive while loaded, and its own Photos opened at the same path.
            try await detach()
            try await attach(stranger)
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            first.remember(photos)
            #expect(names(first) == ["Photos", "local0"] && saved() == 3)
            #expect(names(load()) == ["Photos", "local0"])
            // The loaded recents follow the drives as they go and come, with nothing opened: the
            // second drive's Photos leaves the menu, the first's comes back, and its bookmark
            // grants access again.
            try await detach()
            try await eventually { names(first) == ["local0"] }
            #expect(names(first) == ["local0"])
            #expect(first.access(to: photos) == nil)
            try await attach(drive)
            try await eventually { names(first) == ["local0", "Photos"] }
            #expect(names(first) == ["local0", "Photos"])
            #expect(first.access(to: photos) != nil)
            // Each drive's Photos back with its drive, in its own place: the first drive's is the
            // oldest recent, the second's (newer, and away now) the newest.
            #expect(names(load()) == ["local0", "Photos"] && saved() == 3)
            try await detach()
            try await attach(stranger)
            #expect(names(load()) == ["Photos", "local0"] && saved() == 3)
            // Both drives away: their places are kept through a launch and a folder opened.
            try await detach()
            let away = load()
            #expect(names(away) == ["local0"] && saved() == 3)
            away.remember(locals[1])
            #expect(names(away) == ["local1", "local0"] && saved() == 4)
            // Then ten newer folders: both drives' folders are pushed out, and stay out when one
            // of the ten is deleted and a drive is back.
            for folder in locals[1...10] { away.remember(folder) }
            #expect(saved() == 10)
            try FileManager.default.removeItem(at: locals[5])
            try await attach(drive)
            let back = load()
            #expect(!names(back).contains("Photos") && names(back).count == 9)
        } catch {
            _ = try? await hdiutil("detach", "-quiet", "-force", mount.path)
            throw error
        }
        _ = try? await hdiutil("detach", "-quiet", "-force", mount.path)
    }

    #if DEBUG
    @MainActor @Test func snapshotProtection() {
        let folder = URL(fileURLWithPath: "/tmp/missing-3452")
        #expect(SnapshotHarness.overlaps(URL(fileURLWithPath: "/private/tmp/missing-3452/captures"), folder))
        #expect(!SnapshotHarness.overlaps(URL(fileURLWithPath: "/tmp/missing-3452-other"), folder))
    }
    #endif

    @MainActor @Test func lastWindowQuits() {
        // Keep the objects alive so their identifiers stay distinct.
        let windows = (NSObject(), NSObject(), NSObject())
        let a = ObjectIdentifier(windows.0), b = ObjectIdentifier(windows.1), settings = ObjectIdentifier(windows.2)
        #expect(Router.closesLast(a, open: [a], pending: false))
        #expect(!Router.closesLast(a, open: [a, b], pending: false))
        #expect(!Router.closesLast(a, open: [a], pending: true))
        // Closing Settings, or any window that isn't a viewer, never quits.
        #expect(!Router.closesLast(settings, open: [a], pending: false))
        withExtendedLifetime(windows) {}
    }

    /// A package handed over directly opens its folder with it selected, never its insides.
    @Test func aPackageOpensItsFolder() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let letter = base.appending(path: "Letter.rtfd")
        try FileManager.default.createDirectory(at: letter, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data(#"{\rtf1 hi}"#.utf8).write(to: letter.appending(path: "TXT.rtf"))
        let request = OpenRequest(letter)
        #expect(request.folder.lastPathComponent == base.lastPathComponent && request.file?.lastPathComponent == "Letter.rtfd")
    }
}
