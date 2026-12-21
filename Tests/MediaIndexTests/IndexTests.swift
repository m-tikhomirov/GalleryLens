import Foundation
import Synchronization
import Testing
@testable import MediaIndex

private let root = URL(fileURLWithPath: "/private/tmp/test-root")
private func stamp(_ name: String, size: Int64 = 1, created: Date? = nil) -> FileStamp {
    FileStamp(url: root.appending(path: name), size: size, modified: Date(timeIntervalSince1970: 10),
              created: created, inode: 1)
}

@Test func enumeration() async throws {
    let empty = FolderIndex(root, list: { _, _ in [] })
    #expect(try await empty.scan().isEmpty)
    for error in [FolderError.denied, .missing, .unreadable, .notFolder] {
        let index = FolderIndex(root, list: { _, _ in throw error })
        await #expect(throws: error) { try await index.scan() }
    }
    let fixture = try Fixture()
    defer { fixture.remove() }
    try fixture.jpeg("source.jpg")
    let bytes = try Data(contentsOf: fixture.url.appending(path: "source.jpg"))
    for name in ["edit.AaE", ".hidden", "broken.jpg", "bad.png", "bad.MOV", "text.txt"] {
        try bytes.prefix(30).write(to: fixture.url.appending(path: name))
    }
    let items = try await FolderIndex(fixture.url).scan()
    #expect(items.count == 5)
    // A broken photo or movie keeps its kind and carries the failure; a text file is a document.
    let kinds = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
    #expect(["broken.jpg", "bad.png", "bad.MOV"].allSatisfy { kinds[$0]?.metadata.failure != nil })
    #expect(kinds["broken.jpg"]?.kind == .still && kinds["bad.png"]?.kind == .still && kinds["bad.MOV"]?.kind == .video)
    #expect(kinds["text.txt"]?.kind == .document && kinds["text.txt"]?.metadata.failure == nil)
    let missing = await MetadataReader.read(stamp("missing.jpg"), zone: .gmt)
    #expect(missing.kind == .still && missing.failure != nil)
}

@Test func pairing() async throws {
    let names = ["a.jpg","renamed.mov","renamed.jpg","b.jpg","b.MOV","c.jpg","C.Mov","d.mov","d.jpg"]
    let index = FolderIndex(root, list: { _, _ in names.map { stamp($0) } }) { file, _ in
        let name = file.url.lastPathComponent
        var m = Metadata(kind: name.hasSuffix("jpg") ? .still : .video)
        m.identifier = ["a.jpg": "match", "renamed.mov": "match", "b.jpg":"b", "b.MOV":"other"][name]
        m.duration = name == "d.mov" ? 4 : 2
        return m
    }
    let items = try await index.scan()
    #expect(items.count == 7)
    #expect(items.first { $0.id == "a.jpg" }?.pairing == .identifier)
    #expect(items.first { $0.id == "c.jpg" }?.pairing == .basename)
    #expect(items.map(\.id) == ["a.jpg","b.MOV","b.jpg","c.jpg","d.jpg","d.mov","renamed.jpg"])
}

@Test func datesAndKeys() throws {
    let zone = TimeZone(secondsFromGMT: -3600)!
    #expect(stamp("a").fallback(zone: zone)?.source == .modification)
    #expect(stamp("a").fallback(zone: zone)?.day == "1969-12-31")
    #expect(stamp("a", created: .distantPast).fallback(zone: .gmt)?.source == .creation)
    #expect(Capture.parse("2025:07:01 08:00:00", source: .exif, zone: zone)?.offset == -3600)
    #expect(Capture.parse("2025-07-01T08:00:00.530-07:00", source: .quickTime, zone: zone)?.offset == -25200)
    let still = MediaFile(stamp: stamp("a.jpg"), metadata: Metadata(kind: .still))
    func item(_ size: Int64) -> MediaItem {
        MediaItem(id: "a", primary: still, motion: MediaFile(stamp: stamp("a.mov", size: size), metadata: Metadata(kind: .video)))
    }
    #expect(ThumbnailKey(item(1)) != ThumbnailKey(item(2)))
    let other = MediaItem(id: "other", primary: still)
    let delta = IndexDelta(previous: [item(1)], current: [item(2), other])
    #expect(delta.changed == ["a"] && delta.added == ["other"] && delta.removed.isEmpty)
}

extension IndexDelta {
    /// Only news that a directory is still changing: the list itself is as it was.
    var isNotice: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty && !unsettled.isEmpty }
}

private actor Updates {
    var events: [IndexDelta] = []
    func record(_ delta: IndexDelta) { events.append(delta) }
    func waitFor(_ n: Int) async throws -> IndexDelta {
        for _ in 0..<100 where events.count < n { try await Task.sleep(for: .milliseconds(50)) }
        try #require(events.count >= n)
        return events[n - 1]
    }
    /// The first update after the first `n` that changes the list (notices that a directory is
    /// still changing aside): at most five seconds.
    func waitForChange(after n: Int) async throws -> IndexDelta {
        func change() -> IndexDelta? {
            events.dropFirst(n).first { !$0.added.isEmpty || !$0.removed.isEmpty || !$0.changed.isEmpty }
        }
        for _ in 0..<100 where change() == nil { try await Task.sleep(for: .milliseconds(50)) }
        return try #require(change())
    }
    /// Whether the updates after the first `n` left the list alone (saying, at most, that a
    /// directory is still changing).
    func quiet(after n: Int) -> Bool {
        events.dropFirst(n).allSatisfy { $0.added.isEmpty && $0.removed.isEmpty && $0.changed.isEmpty }
    }
    /// The first update that adds `id`: at most five seconds.
    func waitForAdded(_ id: String) async throws -> IndexDelta {
        for _ in 0..<100 where !events.contains(where: { $0.added.contains(id) }) { try await Task.sleep(for: .milliseconds(50)) }
        return try #require(events.first { $0.added.contains(id) })
    }
}

@Test func watching() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let index = FolderIndex(fixture.url)
    let history = Updates()
    let task = Task { try await index.observe(recursive: false) { _, delta in await history.record(delta) } }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    let url = fixture.url.appending(path: "clip.mov")
    // While the clip grows the list doesn't change (the updates only say its directory is still
    // changing); it arrives, and later changes, once settled.
    for size in 1...10 {
        try Data(repeating: 0, count: size).write(to: url)
        try await Task.sleep(for: .milliseconds(95))
    }
    #expect(await history.quiet(after: 1))
    let added = try await history.waitForChange(after: 1)
    #expect(added.added == ["clip.mov"] && added.unsettled.isEmpty)
    let listed = await history.events.count
    for size in 11...20 {
        try Data(repeating: 1, count: size).write(to: url)
        try await Task.sleep(for: .milliseconds(95))
    }
    #expect(await history.quiet(after: listed))
    #expect(try await history.waitForChange(after: listed).changed == ["clip.mov"])
    let changed = await history.events.count
    try FileManager.default.removeItem(at: url)
    #expect(try await history.waitForChange(after: changed).removed == ["clip.mov"])
    task.cancel()
    _ = await task.result
}

@Test func progressive() async throws {
    let files = (0..<300).map { stamp("\($0).mov") } + [stamp("last.jpg")]
    let index = FolderIndex(root, list: { _, _ in files }) { entry, _ in
        var m = Metadata(kind: entry.url.pathExtension == "jpg" ? .still : .video)
        if ["0.mov", "last.jpg"].contains(entry.url.lastPathComponent) { m.identifier = "pair" }
        return m
    }
    let history = Updates()
    let items = try await index.scan { items in
        #expect(!items.contains { $0.id == "0.mov" })
        await history.record(IndexDelta(previous: [], current: items))
    }
    #expect(await history.events.count > 0)
    #expect(items.count == 300)
}

@Test func realPaths() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let url = fixture.url.appending(path: "photo.jpg")
    await #expect(throws: FolderError.missing) { try await FolderIndex(url).scan() }
    try fixture.jpeg("photo.jpg")
    await #expect(throws: FolderError.notFolder) { try await FolderIndex(url).scan() }
    guard geteuid() != 0 else { return }
    let index = FolderIndex(fixture.url)
    defer { chmod(fixture.url.path, 0o700); chmod(url.path, 0o600) }
    #expect(try await index.scan().first?.kind == .still)
    try #require(chmod(url.path, 0) == 0)
    #expect(try await index.scan().first.map { $0.kind == .still && $0.metadata.failure != nil } == true)
    try #require(chmod(url.path, 0o600) == 0)
    #expect(try await index.scan().first?.kind == .still)
    for mode: mode_t in [0o400, 0] {
        try #require(chmod(fixture.url.path, mode) == 0)
        await #expect(throws: FolderError.denied) { try await index.scan() }
    }
}

@Test func stillBeingCopied() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let index = FolderIndex(fixture.url, read: { file, _ in
        var m = Metadata(kind: file.url.pathExtension == "mov" ? .video : .still)
        m.identifier = "content"
        return m
    })
    let history = Updates()
    let task = Task { try await index.observe(recursive: false) { _, delta in await history.record(delta) } }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    try Data(count: 10).write(to: fixture.url.appending(path: "clip.mov"))
    for size in 1...12 {
        try Data(count: size).write(to: fixture.url.appending(path: "photo.heic"))
        try await Task.sleep(for: .milliseconds(95))
    }
    // While the photo grows it isn't listed; the updates meanwhile only say its directory is
    // unsettled. It arrives once it has settled, with nothing unsettled left.
    let growing = await history.events.dropFirst()
    #expect(growing.allSatisfy { $0.added.isEmpty && $0.unsettled == [fixture.url.path] })
    let settled = try await history.waitForAdded("photo.heic")
    #expect(settled.added == ["photo.heic"] && settled.unsettled.isEmpty)
    task.cancel()
    _ = await task.result
}

/// With subdirectories, a still and a movie pair by identifier across directories: a photo listed
/// in one, then its movie copying into another, is reported as the other directory unsettled
/// (the model then deletes nothing); a stable new movie is held back while a still grows
/// anywhere, its own directory quiet.
@Test func pairsAcrossDirectories() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let a = fixture.url.appending(path: "A"), b = fixture.url.appending(path: "B")
    for directory in [a, b] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    let index = FolderIndex(fixture.url, read: { file, _ in
        var m = Metadata(kind: file.url.pathExtension == "mov" ? .video : .still)
        m.identifier = "content"
        return m
    })
    let history = Updates()
    let task = Task { try await index.observe(recursive: true) { _, delta in await history.record(delta) } }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    try Data(count: 10).write(to: a.appending(path: "p.heic"))
    _ = try await history.waitForAdded("A/p.heic")
    var seen = await history.events.count
    for size in 1...12 {
        try Data(count: size).write(to: b.appending(path: "renamed.mov"))
        try await Task.sleep(for: .milliseconds(95))
    }
    #expect(await history.events.dropFirst(seen).contains { $0.unsettled == [b.path] })
    for _ in 0..<100 where await history.events.last?.unsettled.isEmpty != true { try await Task.sleep(for: .milliseconds(50)) }

    seen = await history.events.count
    try Data(count: 10).write(to: a.appending(path: "q.mov"))
    for size in 1...12 {
        try Data(count: size).write(to: b.appending(path: "s.heic"))
        try await Task.sleep(for: .milliseconds(95))
    }
    let meanwhile = await history.events.dropFirst(seen)
    #expect(meanwhile.contains { $0.unsettled == [b.path] })
    #expect(meanwhile.allSatisfy { $0.unsettled.isEmpty || !$0.added.contains("A/q.mov") })
    task.cancel()
    _ = await task.result
}

/// A photo already listed, then its video copying in: the list doesn't change while the video
/// grows, but its directory is reported unsettled until the video settles, so nothing there is
/// deleted half a pair.
@Test func movieBeingCopied() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let index = FolderIndex(fixture.url, read: { file, _ in
        var m = Metadata(kind: file.url.pathExtension == "mov" ? .video : .still)
        m.identifier = "content"
        return m
    })
    let history = Updates()
    let task = Task { try await index.observe(recursive: false) { _, delta in await history.record(delta) } }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    try Data(count: 10).write(to: fixture.url.appending(path: "photo.heic"))
    _ = try await history.waitForAdded("photo.heic")
    let listed = await history.events.count
    for size in 1...12 {
        try Data(count: size).write(to: fixture.url.appending(path: "photo.mov"))
        try await Task.sleep(for: .milliseconds(95))
    }
    let meanwhile = await history.events.dropFirst(listed)
    #expect(meanwhile.contains { $0.unsettled == [fixture.url.path] && $0.added.isEmpty && $0.removed.isEmpty && $0.changed.isEmpty })
    for _ in 0..<100 where await history.events.last?.unsettled.isEmpty != true { try await Task.sleep(for: .milliseconds(50)) }
    #expect(await history.events.last?.unsettled.isEmpty == true)
    task.cancel()
    _ = await task.result
}

@Test func rootDisappears() async throws {
    enum Change { case rename, remove, moveParent, replace }
    for change in [Change.rename, .remove, .moveParent, .replace] {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let parent = fixture.url.appending(path: "parent")
        let original = parent.appending(path: "folder")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        let history = Updates()
        let index = FolderIndex(original)
        let task = Task {
            do {
                try await index.observe(recursive: false) { _, delta in await history.record(delta) }
            } catch FolderError.missing {
                await history.record(IndexDelta(previous: [], current: []))
            }
        }
        defer { task.cancel() }
        _ = try await history.waitFor(1)
        switch change {
        case .rename, .replace:
            try FileManager.default.moveItem(at: original, to: fixture.url.appending(path: "moved"))
            if change == .replace { try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true) }
        case .moveParent:
            try FileManager.default.moveItem(at: parent, to: fixture.url.appending(path: "moved"))
        case .remove:
            try FileManager.default.removeItem(at: original)
        }
        _ = try await history.waitFor(2)
        task.cancel()
        _ = try await task.value
    }
}

/// Only a file that may be a still holds movies back: a document and a document package that
/// keep changing don't delay a movie that has settled.
@Test func changingDocumentsDontHoldMoviesBack() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let index = FolderIndex(fixture.url, read: { file, _ in
        Metadata(kind: file.url.pathExtension == "mov" ? .video : .document)
    })
    let history = Updates()
    let task = Task { try await index.observe(recursive: false) { _, delta in await history.record(delta) } }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    let package = fixture.url.appending(path: "Notes.pages")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    try Data(count: 10).write(to: fixture.url.appending(path: "clip.mov"))
    for size in 1...12 {
        try Data(count: size).write(to: fixture.url.appending(path: "notes.txt"))
        try Data(count: size).write(to: package.appending(path: "part\(size)"))
        try await Task.sleep(for: .milliseconds(95))
    }
    // The movie was out while both documents were still changing.
    let first = try await history.waitFor(2)
    #expect(first.added.contains("clip.mov") && !first.added.contains("notes.txt") && !first.added.contains("Notes.pages"))
    task.cancel()
    _ = await task.result
}

/// A short clip next to an untyped file that is still empty, then fills with JPEG bytes: the
/// clip never publishes on its own; the only addition is the Live Photo pair.
@Test func anEmptyUntypedFileHoldsItsClip() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let source = try Fixture()
    defer { source.remove() }
    try source.jpeg("photo.jpg")
    try await source.movie("clip.mov")
    let jpeg = try Data(contentsOf: source.url.appending(path: "photo.jpg"))
    let movie = source.url.appending(path: "clip.mov"), bin = fixture.url.appending(path: "IMG.bin")
    // Each sample the watcher takes is scripted: the folder changes just before it's listed.
    // A: the movie alone. B: the same movie and a new, empty, untyped file. C: that file's
    // JPEG bytes. D on: settled.
    let script = Mutex((armed: false, step: 0, seen: [[String: Int64]]()))
    let index = FolderIndex(fixture.url, list: { root, recursive in
        let step = script.withLock { state -> Int in
            guard state.armed else { return 0 }
            state.step += 1
            return state.step
        }
        switch step {
        case 1: try FileManager.default.copyItem(at: movie, to: fixture.url.appending(path: "IMG.mov"))
        case 2: try Data().write(to: bin)
        case 3: try jpeg.write(to: bin)
        default: break
        }
        let stamps = try Directory.list(root, recursive: recursive) { _ in }
        if step > 0 {
            script.withLock { $0.seen.append(Dictionary(uniqueKeysWithValues: stamps.map { ($0.url.lastPathComponent, $0.size) })) }
        }
        return stamps
    })
    let history = Updates()
    let task = Task { try await index.observe(recursive: false) { _, delta in await history.record(delta) } }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    script.withLock { $0.armed = true }
    // Wake the watcher; a hidden file isn't listed.
    try Data().write(to: fixture.url.appending(path: ".nudge"))
    let added = try await history.waitForChange(after: 1)
    #expect(added.added == ["IMG.bin"])
    let seen = script.withLock { $0.seen }
    try #require(seen.count >= 4)
    #expect(seen[0] == ["IMG.mov": seen[0]["IMG.mov"]!] && seen[0]["IMG.mov"]! > 0)
    #expect(seen[1] == ["IMG.mov": seen[0]["IMG.mov"]!, "IMG.bin": 0])
    #expect(seen[2]["IMG.bin"] == Int64(jpeg.count) && seen[3] == seen[2])
    // Nothing changed the list before the pair settled (only notices that the directory was
    // still changing): no movie alone, no empty file.
    try await Task.sleep(for: .milliseconds(600))
    let events = await history.events.dropFirst()
    #expect(events.filter { !$0.isNotice }.count == 1 && events.allSatisfy { !$0.added.contains("IMG.mov") })
    let items = try await index.scan()
    #expect(items.count == 1 && items.first?.kind == .live && items.first?.motion?.url.lastPathComponent == "IMG.mov")
    task.cancel()
    _ = await task.result
}

/// A published oversized package that keeps changing keeps its last reading, stamp and all, until
/// two samples agree; then it is read once.
@Test func aGrowingOversizedPackageKeepsItsReading() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let package = fixture.url.appending(path: "Big.pages")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    @Sendable func stamp(_ size: Int64) -> FileStamp {
        FileStamp(url: package, size: size, modified: Date(timeIntervalSince1970: Double(size)), created: nil, inode: 7, isPackage: true)
    }
    // Before arming: one size. Then it grows over four samples and settles.
    let sizes: [Int64] = [2, 3, 4, 5, 5]
    let script = Mutex((armed: false, step: 0))
    let reads = Mutex(0)
    let index = FolderIndex(fixture.url, list: { _, _ in
        let size = script.withLock { state -> Int64 in
            guard state.armed else { return 1 }
            state.step += 1
            return sizes[min(state.step, sizes.count) - 1]
        }
        return [stamp(size)]
    }, read: { _, _ in
        reads.withLock { $0 += 1 }
        return Metadata(kind: .document)
    })
    let history = Updates()
    // Reads as of each publish that changes the list (not the notices that the directory is still
    // changing): later completed rescans (a stray folder event) may read again.
    let seen = Mutex([Int]())
    let task = Task {
        try await index.observe(recursive: false) { _, delta in
            if !delta.isNotice { seen.withLock { $0.append(reads.withLock { $0 }) } }
            await history.record(delta)
        }
    }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    #expect(reads.withLock { $0 } == 1)
    script.withLock { $0.armed = true }
    try Data().write(to: fixture.url.appending(path: ".nudge"))
    // The first change after arming is the settled one: the growing samples changed and read
    // nothing (only saying the directory was unsettled), and it was read once.
    let settled = try await history.waitForChange(after: 1)
    #expect(settled.changed == ["Big.pages"] && settled.unsettled.isEmpty)
    #expect(seen.withLock { $0 }.prefix(2) == [1, 2])
    #expect(script.withLock { $0.step } >= sizes.count)
    task.cancel()
    _ = await task.result
}

/// An unchanged oversized package stays as it was while a sibling is still being copied in:
/// no reads, no republish, until the folder settles; then each is read once.
@Test func anOversizedPackageWaitsOutACopyBesideIt() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let package = fixture.url.appending(path: "Big.pages"), notes = fixture.url.appending(path: "notes.txt")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    let big = FileStamp(url: package, size: 9, modified: Date(timeIntervalSince1970: 9), created: nil, inode: 7, isPackage: true)
    @Sendable func copying(_ size: Int64) -> FileStamp {
        FileStamp(url: notes, size: size, modified: Date(timeIntervalSince1970: Double(size)), created: nil, inode: 8)
    }
    // notes.txt grows over four samples, then settles.
    let sizes: [Int64] = [1, 2, 3, 4, 4]
    let script = Mutex((armed: false, step: 0))
    let reads = Mutex([String: Int]())
    let index = FolderIndex(fixture.url, list: { _, _ in
        let step = script.withLock { state -> Int in
            guard state.armed else { return 0 }
            state.step += 1
            return state.step
        }
        return step == 0 ? [big] : [big, copying(sizes[min(step, sizes.count) - 1])]
    }, read: { stamp, _ in
        reads.withLock { $0[stamp.url.lastPathComponent, default: 0] += 1 }
        return Metadata(kind: .document)
    })
    let history = Updates()
    // Reads as of each publish that changes the list (not the notices that the directory is still
    // changing): later completed rescans (a stray folder event) may read again.
    let seen = Mutex([[String: Int]]())
    let task = Task {
        try await index.observe(recursive: false) { _, delta in
            if !delta.isNotice { seen.withLock { $0.append(reads.withLock { $0 }) } }
            await history.record(delta)
        }
    }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    #expect(reads.withLock { $0 } == ["Big.pages": 1])
    script.withLock { $0.armed = true }
    try Data().write(to: fixture.url.appending(path: ".nudge"))
    // The first change after arming is the settled one: the list didn't change (only the directory
    // was reported unsettled), and the package wasn't read, while the copy ran; then the package
    // was read once for the completed rescan.
    let settled = try await history.waitForChange(after: 1)
    #expect(settled.added == ["notes.txt"] && settled.unsettled.isEmpty)
    #expect(seen.withLock { $0 }.prefix(2) == [["Big.pages": 1], ["Big.pages": 2, "notes.txt": 1]])
    #expect(script.withLock { $0.step } >= sizes.count)
    task.cancel()
    _ = await task.result
}

/// A package replaced while a sibling is still being copied is published once, then held as
/// it is until the copy ends.
@Test func aReplacedPackageGoesThroughDuringACopy() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let package = fixture.url.appending(path: "Big.pages"), notes = fixture.url.appending(path: "notes.txt")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    @Sendable func big(_ inode: UInt64) -> FileStamp {
        FileStamp(url: package, size: 9, modified: Date(timeIntervalSince1970: 9), created: nil, inode: inode, isPackage: true)
    }
    @Sendable func copying(_ size: Int64) -> FileStamp {
        FileStamp(url: notes, size: size, modified: Date(timeIntervalSince1970: Double(size)), created: nil, inode: 8)
    }
    // The replacement (a new inode) arrives with the copy's first sample and stays put while
    // notes.txt grows over six samples, then everything settles.
    let sizes: [Int64] = [1, 2, 3, 4, 5, 6, 6]
    let script = Mutex((armed: false, step: 0))
    let reads = Mutex([String: Int]())
    let index = FolderIndex(fixture.url, list: { _, _ in
        let step = script.withLock { state -> Int in
            guard state.armed else { return 0 }
            state.step += 1
            return state.step
        }
        return step == 0 ? [big(7)] : [big(70), copying(sizes[min(step, sizes.count) - 1])]
    }, read: { stamp, _ in
        reads.withLock { $0[stamp.url.lastPathComponent, default: 0] += 1 }
        return Metadata(kind: .document)
    })
    let history = Updates()
    let seen = Mutex([[String: Int]]())
    let inodes = Mutex([UInt64]())
    let task = Task {
        try await index.observe(recursive: false) { items, delta in
            seen.withLock { $0.append(reads.withLock { $0 }) }
            inodes.withLock { $0.append(items.first { $0.id == "Big.pages" }?.primary.stamp.inode ?? 0) }
            await history.record(delta)
        }
    }
    defer { task.cancel() }
    _ = try await history.waitFor(1)
    script.withLock { $0.armed = true }
    try Data().write(to: fixture.url.appending(path: ".nudge"))
    // Second publish: the replacement, during the copy. Third: the settled copy.
    let replaced = try await history.waitFor(2)
    let settled = try await history.waitFor(3)
    #expect(replaced.changed == ["Big.pages"] && replaced.added.isEmpty)
    #expect(settled.added == ["notes.txt"])
    #expect(inodes.withLock { $0 }.prefix(3) == [7, 70, 70])
    // The replacement was read once when it went through and not again until the copy ended.
    #expect(seen.withLock { $0 }.prefix(3) == [["Big.pages": 1], ["Big.pages": 2], ["Big.pages": 3, "notes.txt": 1]])
    task.cancel()
    _ = await task.result
}

@Test func generatedFiles() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    try fixture.jpeg("Test.JpG")
    try await fixture.movie("test.MOV")
    let items = try await FolderIndex(fixture.url, zone: .gmt).scan()
    try #require(items.count == 1)
    let item = items[0]
    #expect(item.kind == .live && item.pairing == .basename)
    #expect(item.metadata.width == 640 && item.metadata.height == 1280)
    #expect(item.day == "2024-10-19" && item.metadata.capture?.offset == 14400)
    let clip = try #require(item.motion)
    #expect(clip.metadata.identifier == "abc123")
    #expect(clip.metadata.capture?.day == "2024-10-18")
    #expect(clip.metadata.capture?.date == item.metadata.capture?.date)
    #expect(clip.metadata.width == 180 && clip.metadata.height == 320)
    let image = try #require(await Thumbnails().load(item))
    #expect(image.image.height == 768 && image.image.width == 384)
    #expect(image.colors.count == 4 && image.colors[0] > 0)
    let poster = try #require(await Thumbnails().load(MediaItem(id: "clip", primary: clip)))
    #expect(poster.image.width < poster.image.height)
}
