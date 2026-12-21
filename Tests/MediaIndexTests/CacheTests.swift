import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import MediaIndex

@Test func cacheAndFolders() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let fm = FileManager.default
    let path = f.url.appending(path: "Album/Night")
    try fm.createDirectory(at: path, withIntermediateDirectories: true)
    try f.jpeg("photo.jpg")
    try f.jpeg("Album/Night/photo.jpg")
    try fm.createSymbolicLink(at: path.appending(path: "cycle"), withDestinationURL: f.url)
    let index = FolderIndex(f.url)
    #expect(try await index.scan().count == 1)
    let items = try await index.scan(recursive: true)
    try #require(items.count == 2)
    let nested = try #require(items.first { $0.subfolder == "Album/Night" })
    #expect(nested.id == "Album/Night/photo.jpg")
    if geteuid() != 0 {
        defer { chmod(path.path, 0o700) }
        try #require(chmod(path.path, 0) == 0)
        #expect(try await index.scan(recursive: true).count == 1)
        #expect(await index.skippedFolders == 1)
    }

    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache"))
    let original = try #require(await Thumbnails(disk: disk).load(nested))
    #expect(await disk.usage > 0)
    let reloaded = try #require(await Thumbnails(disk: disk, decoder: { _,_ in nil }).load(nested))
    #expect(reloaded.colors == original.colors)
    let stamp = nested.primary.stamp
    for replace in [true, false] {
        let changed = FileStamp(url: stamp.url, size: stamp.size,
                                modified: replace ? stamp.modified : .distantPast, created: stamp.created,
                                inode: replace ? stamp.inode + 1 : stamp.inode, changed: stamp.changed)
        let next = MediaItem(id: nested.id, primary: MediaFile(stamp: changed, metadata: nested.metadata))
        #expect(await disk.read(ThumbnailKey(next)) == nil)
    }
    #expect(await disk.read(ThumbnailKey(nested, edge: 256)) == nil)
    await disk.clear()
    #expect(await disk.usage == 0)
    let small = ThumbnailDisk(directory: f.url.appending(path: "small"), budget: 64)
    let keys = [ThumbnailKey(nested), ThumbnailKey(nested, edge: 100), ThumbnailKey(nested, edge: 200)]
    let value = Data(count: 32)
    for key in keys.prefix(2) { await small.write(value, for: key) }
    _ = await small.read(keys[0])
    await small.write(value, for: keys[2])
    #expect(await small.read(keys[0]) != nil)
    #expect(await small.read(keys[1]) == nil)
    #expect(await small.usage == 64)
}

/// A real folder of photos (GALLERYLENS_ACCEPTANCE_DIR) reopens from the thumbnail cache alone,
/// within a second.
@Test(.enabled(if: ProcessInfo.processInfo.environment["GALLERYLENS_ACCEPTANCE_DIR"] != nil))
func warmReopen() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let path = ProcessInfo.processInfo.environment["GALLERYLENS_ACCEPTANCE_DIR"]!
    let root = URL(fileURLWithPath: path)
    let items = try await FolderIndex(root).scan()
    let cold = Thumbnails(disk: ThumbnailDisk(directory: f.url))
    await cold.prefetch(items)
    let start = ContinuousClock.now
    let reopened = try await FolderIndex(root).scan()
    let indexed = ContinuousClock.now
    let warm = Thumbnails(disk: ThumbnailDisk(directory: f.url), decoder: { _,_ in
        Issue.record("Cache miss on warm open")
        return nil
    })
    await warm.prefetch(reopened)
    let elapsed = indexed.duration(to: .now)
    print("Warm thumbnails \(elapsed), with index \(start.duration(to: .now)), bytes \(await warm.cost)")
    #expect(elapsed <= .seconds(1))
    #expect(reopened.count == items.count)
}

@Test func skipPackagesAndProgressInSubfolders() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let fm = FileManager.default
    for sub in ["Sub", "Lib.bundle"] {
        try fm.createDirectory(at: f.url.appending(path: sub), withIntermediateDirectories: true)
    }
    for name in ["a.jpg","Sub/b.jpg","Lib.bundle/c.jpg"] { try f.jpeg(name) }
    let index = FolderIndex(f.url)
    // A package is one opaque item in either mode; nothing inside it is listed or walked.
    #expect(try await Set(index.scan().map(\.id)) == ["Lib.bundle", "a.jpg"])
    #expect(try await Set(index.scan(recursive: true).map(\.id)) == ["a.jpg", "Lib.bundle", "Sub/b.jpg"])
    let bundle = try #require(try await index.scan(recursive: true).first { $0.id == "Lib.bundle" })
    #expect(bundle.kind == .other && bundle.primary.stamp.opaque && bundle.primary.stamp.revision == nil)
    #expect(!bundle.primary.stamp.sizeKnown && bundle.primary.stamp.cacheable)
    #expect(await index.skippedFolders == 0)
    // Handed over as the root itself, a package is a file, not a folder to read.
    for recursive in [false, true] {
        await #expect(throws: FolderError.notFolder) {
            try await FolderIndex(f.url.appending(path: "Lib.bundle")).scan(recursive: recursive)
        }
    }
    // A document package is walked for its revision, so an edit inside it is seen even though
    // the package's own stamp doesn't change.
    let pages = f.url.appending(path: "Notes.pages")
    try fm.createDirectory(at: pages.appending(path: "Data"), withIntermediateDirectories: true)
    try Data("one".utf8).write(to: pages.appending(path: "Index.zip"))
    try Data("old".utf8).write(to: pages.appending(path: "Data/a.txt"))
    let before = try #require(try await index.scan().first { $0.id == "Notes.pages" })
    #expect(before.kind == .document && before.primary.stamp.revision != nil && before.primary.stamp.cacheable)
    // A same-size change to a child that isn't the newest one.
    try Data("new".utf8).write(to: pages.appending(path: "Data/a.txt"))
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: pages.appending(path: "Data/a.txt").path)
    let after = try #require(try await index.scan().first { $0.id == "Notes.pages" })
    #expect(after.primary.stamp.revision != before.primary.stamp.revision)
    try fm.removeItem(at: pages)
    for i in 0..<300 {
        try fm.copyItem(at: f.url.appending(path: "a.jpg"), to: f.url.appending(path: "Sub/file\(i).jpg"))
    }
    let batches = AsyncStream<Int>.makeStream()
    _ = try await index.scan(recursive: true) { batch in
        if batch.contains(where: { $0.subfolder == "Sub" }) { batches.continuation.yield(batch.count) }
    }
    batches.continuation.finish()
    let first = await batches.stream.first { _ in true }
    #expect(first == 48)
}

/// Overlapping requests for one thumbnail share one load: whatever it decides (a page or only
/// an icon) is what every caller gets now and what a reopen reads back.
@Test func overlappingLoadsAgree() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try "A page of words.".write(to: f.url.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
    let item = try #require(try await FolderIndex(f.url).scan().first)
    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache"))
    let calls = Mutex(0)
    let image = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    // The first render finds the page; any later one would fall back to the icon.
    let thumbnails = Thumbnails(disk: disk, decoder: { _, _ in
        let first = calls.withLock { $0 += 1; return $0 == 1 }
        try? await Task.sleep(for: .milliseconds(150))
        return Thumbnail(image: image, representation: first ? .content : .icon)
    })
    async let tile = thumbnails.load(item)
    async let deck = thumbnails.load(item)
    async let prefetch = thumbnails.load(item, visible: false)
    let results = await [tile, deck, prefetch].map { $0?.representation }
    #expect(results == [.content, .content, .content])
    #expect(calls.withLock { $0 } == 1)
    let reopened = await Thumbnails(disk: disk, decoder: { _, _ in nil }).load(item)
    #expect(reopened?.representation == .content)

    // The only caller giving up stops the work.
    let slow = Thumbnails(decoder: { _, _ in
        try? await Task.sleep(for: .seconds(5))
        return nil
    })
    let waiting = Task { await slow.load(item) }
    try await Task.sleep(for: .milliseconds(30))
    let start = ContinuousClock.now
    waiting.cancel()
    #expect(await waiting.value == nil)
    #expect(start.duration(to: .now) < .seconds(2))
}

/// A load given up while its picture was being encoded never reaches the disk, even when it
/// finishes after the load that replaced it.
@Test func aLoadGivenUpWhileEncodingWritesNothing() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try "A page of words.".write(to: f.url.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
    let item = try #require(try await FolderIndex(f.url).scan().first)
    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache"))
    let image = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let calls = Mutex(0)
    let (started, signal) = AsyncStream<Void>.makeStream()
    let thumbnails = Thumbnails(disk: disk, decoder: { _, _ in
        let first = calls.withLock { $0 += 1; return $0 == 1 }
        return Thumbnail(image: image, representation: first ? .content : .icon)
    }, encoder: { thumbnail in
        if thumbnail.representation == .content {
            signal.yield()
            // Encoding that ignores cancellation, as image encoding does.
            await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { c.resume() } }
        }
        return await thumbnail.serialized()
    })
    let first = Task { await thumbnails.load(item) }
    for await _ in started { break }
    first.cancel()
    try await Task.sleep(for: .milliseconds(60))
    // The replacement decides on the icon and writes it while the first is still encoding.
    #expect(await thumbnails.load(item)?.representation == .icon)
    #expect(await first.value == nil)
    try await Task.sleep(for: .milliseconds(200))
    let reopened = await Thumbnails(disk: disk, decoder: { _, _ in nil }).load(item)
    #expect(reopened?.representation == .icon)

    // A write from a task already given up is dropped at the disk too.
    let other = ThumbnailDisk(directory: f.url.appending(path: "other"))
    let data = try #require(await Thumbnail(image: image, representation: .content).serialized())
    let late = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await other.write(data, for: ThumbnailKey(item))
    }
    await late.value
    #expect(await other.read(ThumbnailKey(item)) == nil)
}

/// An icon AppKit hands back bigger than asked is cached at the asked size, so a reopen reads
/// it from disk and never asks again.
@Test func anOversizedIconIsCachedUsably() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try Data("x".utf8).write(to: f.url.appending(path: "mystery.bin"))
    let item = try #require(try await FolderIndex(f.url).scan().first)
    #expect(item.kind == .other)
    let big = try #require(CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let sources = ThumbnailSources(content: { _, _ in nil }, icon: { _, _ in big })
    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache"))
    let cold = try #require(await Thumbnails(disk: disk, decoder: { await Thumbnails.render($0, edge: $1, sources: sources) }).load(item))
    #expect(cold.representation == .icon && cold.image.width <= 768 && cold.image.height <= 768)
    let asked = Mutex(0)
    let warm = await Thumbnails(disk: disk, decoder: { _, _ in asked.withLock { $0 += 1 }; return nil }).load(item)
    #expect(warm?.representation == .icon && asked.withLock { $0 } == 0)
}
