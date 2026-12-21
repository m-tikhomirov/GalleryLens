import AVFoundation
import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex

private extension Fixture {
    func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: url.appending(path: name))
    }

    /// A real two-page PDF, A5 portrait.
    func pdf(_ name: String) throws {
        var box = CGRect(x: 0, y: 0, width: 420, height: 595)
        let context = try #require(CGContext(url.appending(path: name) as CFURL, mediaBox: &box, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.setFillColor(red: 0.2, green: 0.3, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 40, y: 40, width: 200, height: 100))
            context.endPDFPage()
        }
        context.closePDF()
    }

    /// A real audio-only M4A: a second of silence, AAC.
    func song(_ name: String) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: url.appending(path: name), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
        ])
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        try file.write(from: buffer)
    }

    /// A song tagged with the day it was recorded.
    func song(_ name: String, recorded: String) async throws {
        try song("raw-" + name)
        let raw = url.appending(path: "raw-" + name)
        defer { try? FileManager.default.removeItem(at: raw) }
        let export = try #require(AVAssetExportSession(asset: AVURLAsset(url: raw), presetName: AVAssetExportPresetPassthrough))
        let date = AVMutableMetadataItem()
        date.identifier = .commonIdentifierCreationDate
        date.value = recorded as NSString
        export.metadata = [date]
        try await export.export(to: url.appending(path: name), as: .m4a)
    }

    /// An RTFD package: a directory holding its TXT.rtf.
    func rtfd(_ name: String) throws {
        let package = url.appending(path: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data(#"{\rtf1\ansi Hello}"#.utf8).write(to: package.appending(path: "TXT.rtf"))
    }
}

@Test func declaredFamilies() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.jpeg("photo.jpg")
    let jpeg = try Data(contentsOf: f.url.appending(path: "photo.jpg"))
    try jpeg.write(to: f.url.appending(path: "noextension"))
    try jpeg.write(to: f.url.appending(path: "renamed.bin"))
    try Data((0..<512).map { UInt8(($0 * 37) & 0xFF) }).write(to: f.url.appending(path: "mystery.bin"))
    try f.pdf("paper.pdf")
    try f.write("notes.txt", "Hello")
    try f.write("readme.md", "# Hello")
    try f.write("page.html", "<img src='https://example.com/a.png'>")
    try f.write("art.svg", "<svg xmlns='http://www.w3.org/2000/svg'/>")
    try f.write("letter.eml", "Subject: hi\n\nhello")
    try f.write("edit.AAE", "sidecar")
    try f.song("song.m4a")
    try f.rtfd("Letter.rtfd")

    let items = try await FolderIndex(f.url, zone: .gmt).scan()
    let kinds = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.kind) })
    #expect(kinds["photo.jpg"] == .still && kinds["noextension"] == .still && kinds["renamed.bin"] == .still)
    #expect(kinds["mystery.bin"] == .other)
    #expect(kinds["paper.pdf"] == .document && kinds["notes.txt"] == .document && kinds["readme.md"] == .document)
    #expect(kinds["page.html"] == .other && kinds["art.svg"] == .other && kinds["letter.eml"] == .other)
    #expect(kinds["song.m4a"] == .audio)
    #expect(kinds["Letter.rtfd"] == .document)
    #expect(kinds["edit.AAE"] == nil)

    let pdf = try #require(items.first { $0.id == "paper.pdf" })
    #expect(pdf.metadata.pages == 2 && pdf.metadata.width == 420 && pdf.metadata.height == 595)
    let song = try #require(items.first { $0.id == "song.m4a" })
    #expect(song.metadata.width == song.metadata.height && (song.metadata.duration ?? 0) > 0.9)
    // A text document keeps a page's shape; nothing re-flows when its thumbnail arrives.
    let notes = try #require(items.first { $0.id == "notes.txt" })
    #expect(notes.metadata.width == 1000 && notes.metadata.height == 1414)
}

/// An audio-only M4A is music, even as a short clip beside a still of the same name.
@Test func songsNeverPair() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.jpeg("clip.jpg")
    try f.song("clip.m4a")
    let items = try await FolderIndex(f.url, zone: .gmt).scan()
    #expect(Set(items.map(\.kind)) == [.still, .audio] && items.allSatisfy { $0.motion == nil })
}

@Test func whatHoldsMoviesBack() throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.jpeg("photo.jpg")
    try Data().write(to: f.url.appending(path: "IMG.bin"))
    try Data((0..<512).map { UInt8(($0 * 37) & 0xFF) }).write(to: f.url.appending(path: "junk.bin"))
    try f.write("notes.txt", "Hello")
    func stamp(_ name: String, size: Int64, package: Bool = false) -> FileStamp {
        FileStamp(url: f.url.appending(path: name), size: size, modified: nil, created: nil, inode: 1, isPackage: package)
    }
    #expect(Classifier.holdsMovies(stamp("photo.jpg", size: 100)))
    // An untyped file still empty can't be ruled out yet; junk that isn't an image can.
    #expect(Classifier.holdsMovies(stamp("IMG.bin", size: 0)))
    #expect(!Classifier.holdsMovies(stamp("junk.bin", size: 512)))
    #expect(!Classifier.holdsMovies(stamp("notes.txt", size: 5)))
    #expect(!Classifier.holdsMovies(stamp("Notes.pages", size: 5, package: true)))
    #expect(!Classifier.holdsMovies(stamp("page.html", size: 5)))
}

private actor Spy {
    var content = [String]()
    var icons = [String]()
    func asked(content url: URL) { content.append(url.lastPathComponent) }
    func asked(icon type: UTType?) { icons.append(type?.identifier ?? "-") }
}

private func image() -> CGImage {
    CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
}

/// Network-capable and unknown files never reach Quick Look, on any path that asks for an
/// image, prefetch included. Music and documents do.
@Test func onlyMusicAndDocumentsReachQuickLook() async throws {
    let f = try Fixture()
    defer { f.remove() }
    for name in ["page.html", "art.svg", "letter.eml", "mystery.bin", "saved.webarchive"] { try f.write(name, "x") }
    try f.write("link.webloc", "x")
    try f.pdf("paper.pdf")
    try f.song("song.m4a")
    let items = try await FolderIndex(f.url, zone: .gmt).scan()
    let spy = Spy()
    let sources = ThumbnailSources(content: { url, _ in await spy.asked(content: url); return image() },
                                   icon: { type, _ in await spy.asked(icon: type); return image() })
    let thumbnails = Thumbnails(decoder: { await Thumbnails.render($0, edge: $1, sources: sources) })
    await thumbnails.prefetch(items)
    for item in items { _ = await thumbnails.load(item) }
    #expect(Set(await spy.content) == ["paper.pdf", "song.m4a"])
    #expect(await spy.icons.count == 6)
    for item in items where item.kind == .other {
        #expect(await thumbnails.load(item)?.representation == .icon)
    }
}

/// The disk remembers whether a thumbnail is content or only an icon.
@Test func theCacheKeepsContentApartFromIcons() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.pdf("paper.pdf")
    let items = try await FolderIndex(f.url, zone: .gmt).scan()
    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache", directoryHint: .isDirectory))
    let iconOnly = ThumbnailSources(content: { _, _ in nil }, icon: { _, _ in image() })
    let first = Thumbnails(disk: disk, decoder: { await Thumbnails.render($0, edge: $1, sources: iconOnly) })
    #expect(await first.load(items[0])?.representation == .icon)
    let reopened = Thumbnails(disk: disk, decoder: { _, _ in nil })
    #expect(await reopened.load(items[0])?.representation == .icon)
}

/// A document package too large to fingerprint is read again on every scan and never touches
/// the disk cache, whose entries could outlive an edit inside it.
@Test func anOversizedPackageIsNeverTrusted() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let big = f.url.appending(path: "Big.pages")
    try FileManager.default.createDirectory(at: big, withIntermediateDirectories: true)
    for i in 0...Directory.packageCap { try Data().write(to: big.appending(path: "\(i)")) }
    let index = FolderIndex(f.url, zone: .gmt)
    let first = try #require(try await index.scan().first)
    let second = try #require(try await index.scan().first)
    #expect(first.kind == .document && !first.primary.stamp.cacheable && !first.primary.stamp.sizeKnown)
    #expect(first.id == second.id && first.primary.stamp != second.primary.stamp)
    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache", directoryHint: .isDirectory))
    let thumbnails = Thumbnails(disk: disk, decoder: { _, _ in Thumbnail(image: image(), representation: .content) })
    #expect(await thumbnails.load(first) != nil)
    #expect(await disk.usage == 0)
}

/// Only supported document packages are walked, a package nested inside one is never entered,
/// and a walk that can't read everything gives no revision at all.
@Test func theWalkStopsAtNestedPackages() throws {
    let f = try Fixture()
    defer { f.remove() }
    let letter = f.url.appending(path: "Letter.rtfd")
    let attachment = letter.appending(path: "Lib.bundle")
    try FileManager.default.createDirectory(at: attachment.appending(path: "Contents"), withIntermediateDirectories: true)
    try Data("rtf".utf8).write(to: letter.appending(path: "TXT.rtf"))
    try Data("inner".utf8).write(to: attachment.appending(path: "Contents/inner"))
    var seen = [String]()
    #expect(Directory.fingerprint(letter, visit: { seen.append($0) }) != nil)
    #expect(Set(seen) == ["TXT.rtf", "Lib.bundle"])
    #expect(Classifier.walkable(letter) && !Classifier.walkable(attachment))

    // An unreadable folder inside: unknown, never a partial fingerprint.
    let locked = letter.appending(path: "Locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: locked.appending(path: "secret"))
    guard geteuid() != 0 else { return }
    try #require(chmod(locked.path, 0) == 0)
    defer { chmod(locked.path, 0o700) }
    #expect(Directory.fingerprint(letter) == nil)
}

/// An unchanged untyped file's header is read once, however many times it's asked about.
@Test func theProbeReadsOncePerStamp() throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.jpeg("photo.jpg")
    let jpeg = try Data(contentsOf: f.url.appending(path: "photo.jpg"))
    try jpeg.write(to: f.url.appending(path: "untyped"))
    try jpeg.prefix(4).write(to: f.url.appending(path: "partial"))
    let counter = Classifier.ProbeCounter()
    for name in ["untyped", "partial"] {
        let stamp = FileStamp(url: f.url.appending(path: name), size: name == "partial" ? 4 : Int64(jpeg.count),
                              modified: Date(timeIntervalSince1970: 7), created: nil, inode: UInt64(name.count))
        Classifier.$probeCounter.withValue(counter) {
            _ = Classifier.holdsMovies(stamp)
            _ = Classifier.family(stamp)
            _ = Classifier.holdsMovies(stamp)
        }
        #expect(counter.reads.withLock { $0[stamp.url.path] } == 1, "\(name)")
    }
    // Outside a counting scope nothing is recorded.
    _ = Classifier.probe(FileStamp(url: f.url.appending(path: "untyped"), size: 1, modified: nil, created: nil, inode: 99))
    #expect(counter.reads.withLock { $0.count } == 2)
}

/// An oversized package edited between two separate opens that share one disk cache: the
/// second open never sees the first one's picture.
@Test func anOversizedPackageAcrossOpens() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let big = f.url.appending(path: "Big.pages")
    try FileManager.default.createDirectory(at: big, withIntermediateDirectories: true)
    for i in 0...Directory.packageCap { try Data("a".utf8).write(to: big.appending(path: "\(i)")) }
    let disk = ThumbnailDisk(directory: f.url.appending(path: "cache", directoryHint: .isDirectory))
    actor Count { var renders = 0; func add() { renders += 1 } }
    let count = Count()
    let open: () async throws -> Thumbnail? = {
        let item = try #require(try await FolderIndex(f.url, zone: .gmt).scan().first)
        let thumbnails = Thumbnails(disk: disk, decoder: { _, _ in await count.add(); return Thumbnail(image: image(), representation: .content) })
        return await thumbnails.load(item)
    }
    #expect(try await open() != nil)
    try Data("b".utf8).write(to: big.appending(path: "7"))
    #expect(try await open() != nil)
    let renders = await count.renders, usage = await disk.usage
    #expect(renders == 2 && usage == 0)
}

/// A song's recording date counts whether it names an instant or only a day.
@Test func recordingDaysCount() async throws {
    let plusFour = try #require(TimeZone(secondsFromGMT: 4 * 3600))
    #expect(Capture.parse("2024-10-19", source: .quickTime, zone: plusFour)?.day == "2024-10-19")
    #expect(Capture.parse("2024-10-19", source: .quickTime, zone: .gmt)?.day == "2024-10-19")
    #expect(Capture.parse("2024-10-19T23:30", source: .quickTime, zone: plusFour)?.day == "2024-10-19")
    let stamped = try #require(Capture.parse("2024-10-19T23:30:00-05:00", source: .quickTime, zone: plusFour))
    #expect(stamped.day == "2024-10-19" && stamped.offset == -5 * 3600)
    #expect(Capture.parse("2024-10-19T23:30Z", source: .quickTime, zone: plusFour)?.offset == 0)
    #expect(Capture.parse("2024", source: .quickTime, zone: plusFour) == nil)
    #expect(Capture.parse("2024-13-40", source: .quickTime, zone: plusFour) == nil)

    let f = try Fixture()
    defer { f.remove() }
    try await f.song("session.m4a", recorded: "2024-10-19")
    let song = try #require(try await FolderIndex(f.url, zone: plusFour).scan().first)
    #expect(song.kind == .audio)
    #expect(song.metadata.capture?.day == "2024-10-19" && song.day == "2024-10-19")
    let fileDay = Capture(song.primary.stamp.created ?? .now, zone: plusFour, source: .creation).day
    #expect(fileDay != song.day)
}

/// A PDF page's size is only taken when it is one; an absurd box keeps the family shape and
/// never traps.
@Test func pageShapesAreBounded() async throws {
    #expect(MetadataReader.pageShape(612, 792)! == (612, 792))
    #expect(MetadataReader.pageShape(.infinity, 792) == nil)
    #expect(MetadataReader.pageShape(.nan, 792) == nil)
    #expect(MetadataReader.pageShape(1e30, 1e30) == nil)
    #expect(MetadataReader.pageShape(0.4, 792) == nil)
    #expect(MetadataReader.pageShape(-612, 792) == nil)
    let f = try Fixture()
    defer { f.remove() }
    let huge = String(repeating: "9", count: 40)
    try f.write("huge.pdf", """
    %PDF-1.4
    1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 \(huge) \(huge)] >> endobj
    trailer << /Root 1 0 R >>
    %%EOF
    """)
    let item = try #require(try await FolderIndex(f.url, zone: .gmt).scan().first)
    #expect(item.kind == .document && item.metadata.width < 10_000_000 && item.metadata.height < 10_000_000)
}

/// An RTFD inside a subfolder is one document when subfolders are included; nothing inside it is.
@Test func aNestedRTFDIsOneDocument() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.rtfd("Album/Letter.rtfd")
    try f.jpeg("Album/photo.jpg")
    let items = try await FolderIndex(f.url, zone: .gmt).scan(recursive: true)
    #expect(Set(items.map(\.id)) == ["Album/Letter.rtfd", "Album/photo.jpg"])
    #expect(items.first { $0.id == "Album/Letter.rtfd" }?.kind == .document)
}

/// A JPEG with no extension still pairs with its movie.
@Test func anExtensionlessStillPairs() async throws {
    let f = try Fixture()
    defer { f.remove() }
    try f.jpeg("photo.jpg")
    try FileManager.default.moveItem(at: f.url.appending(path: "photo.jpg"), to: f.url.appending(path: "IMG_7"))
    try await f.movie("IMG_7.mov")
    let items = try await FolderIndex(f.url, zone: .gmt).scan()
    #expect(items.count == 1)
    #expect(items.first?.kind == .live && items.first?.motion?.url.lastPathComponent == "IMG_7.mov")
}
