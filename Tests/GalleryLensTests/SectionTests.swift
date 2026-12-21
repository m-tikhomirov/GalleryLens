import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex
@testable import GalleryLens

private actor SourceSpy {
    var content = [String]()
    var icons = 0
    func asked(content url: URL) { content.append(url.lastPathComponent) }
    func askedIcon() { icons += 1 }
}

@Suite struct SectionTests {
    @MainActor @Test func aFolderWithoutPicturesOpensWhereItsThingsAre() {
        let song = sectionItem("song.m4a", .audio), paper = sectionItem("paper.pdf", .document), odd = sectionItem("odd.bin", .other)
        let music = sectionModel([song])
        #expect(music.filter == .music && music.requestedFilter == .gallery && music.visibleFilters == [.music, .all])
        #expect(sectionModel([paper]).filter == .documents)
        #expect(sectionModel([odd]).filter == .all)
    }

    @MainActor @Test func allHidesWhenItIsGallery() {
        let photos = sectionModel([sectionItem("a.jpg", .still), sectionItem("b.mov", .video)])
        #expect(photos.visibleFilters == [.gallery, .photos, .videos])
        // ⌘7 on a visual-only folder does nothing.
        photos.setFilter(.all)
        #expect(photos.filter == .gallery && photos.requestedFilter == .gallery)
    }

    @MainActor @Test func theAskedForSectionComesBack() {
        let song = sectionItem("song.m4a", .audio), photo = sectionItem("a.jpg", .still)
        let m = sectionModel([song, photo])
        m.setFilter(.music)
        // The last song goes: Gallery stands in. It comes back: so does Music.
        m.replace([photo])
        #expect(m.filter == .gallery && m.requestedFilter == .music)
        m.replace([photo, song])
        #expect(m.filter == .music)
    }

    @MainActor @Test func openingSomethingElsewhereMovesToItsSection() {
        let photo = sectionItem("a.jpg", .still), clip = sectionItem("b.mov", .video)
        let m = sectionModel([photo, clip])
        m.setFilter(.videos)
        m.activate(photo)
        #expect(m.filter == .gallery && m.requestedFilter == .gallery && m.selectedID == photo.id)
    }

    /// A provisional batch with only documents shows Documents; when photos arrive, Gallery
    /// returns, unless something was opened explicitly, in which case its section stays.
    @MainActor @Test func explicitOpensPinTheirSectionAcrossBatches() {
        let paper = sectionItem("paper.pdf", .document), photo = sectionItem("a.jpg", .still)
        let passive = sectionModel([paper])
        #expect(passive.filter == .documents)
        passive.replace([paper, photo])
        #expect(passive.filter == .gallery)

        // A dropped file, the I key, and the context menu's Show Info all pin.
        for route in ["drop", "key", "menu"] {
            let m = sectionModel([])
            switch route {
            case "drop":
                m.requested = paper.url
                m.replace([paper])
            default:
                m.replace([paper])
                m.select(paper)
                if route == "key" { m.toggleInfo() } else { m.info(paper) }
            }
            #expect(m.onStage && m.selectedID == paper.id && m.requestedFilter == .documents)
            m.replace([paper, photo])
            #expect(m.filter == .documents && m.selectedID == paper.id, "\(route)")
        }
    }

    @MainActor @Test func openingKeepsTheSectionYouAreIn() {
        let clip = sectionItem("b.mov", .video), live = sectionItem("c.heic", .live), paper = sectionItem("paper.pdf", .document)
        let m = sectionModel([sectionItem("a.jpg", .still), clip, live, paper])
        for (section, target) in [(Filter.videos, clip), (.live, live), (.all, paper)] {
            m.closeStage()
            m.setFilter(section)
            m.activate(target)
            #expect(m.filter == section && m.requestedFilter == section && m.selectedID == target.id)
        }
    }

    /// A show started in a fallback stays in it, and Esc lands on its last slide.
    @MainActor @Test func aShowStartedInAFallbackStaysThere() {
        let photo = sectionItem("a.jpg", .still, day: 0), clip = sectionItem("b.mov", .video, day: 1)
        let m = sectionModel([photo, clip])
        m.setFilter(.videos)
        m.replace([photo])
        #expect(m.filter == .gallery)
        m.startSlideshow(day: photo.day, wait: { _ in try await Task.sleep(for: .seconds(3600)) })
        #expect(m.slideshow != nil && m.requestedFilter == .gallery)
        m.replace([photo, clip])
        #expect(m.filter == .gallery && m.slideshow != nil)
        m.endSlideshow()
        #expect(m.onStage && m.selectedID == photo.id)
    }

    @MainActor @Test func slideshowsAreVisual() {
        let m = sectionModel([sectionItem("a.jpg", .still), sectionItem("song.m4a", .audio), sectionItem("paper.pdf", .document), sectionItem("odd.bin", .other)])
        m.setFilter(.all)
        #expect(m.slides().map(\.id) == ["a.jpg"])
        m.setFilter(.music)
        #expect(m.slides().isEmpty)
    }

    @Test func sectionsInDockOrder() {
        #expect(Filter.allCases == [.gallery, .photos, .live, .videos, .music, .documents, .all])
        #expect(Filter.allCases.map(\.shortcut) == (1...7).map { "⌘\($0)" })
    }

    /// Only allowed types whose content thumbnail came back get a live Quick Look preview, so a
    /// document opened before its thumbnail is known waits, and an icon-only one never gets one.
    /// Every type that may preview live is a document family to the classifier, so the lists the
    /// two share can't drift apart: a live type nothing classifies would never preview.
    @Test func everyLivePreviewTypeIsADocument() {
        for type in PreviewPolicy.live {
            #expect(Classifier.documentTypes.contains { type.conforms(to: $0) }, "\(type.identifier)")
        }
    }

    @MainActor @Test func livePreviewsNeedAnAllowedTypeAndContent() {
        let paper = sectionItem("paper.pdf", .document), data = sectionItem("data.json", .document), song = sectionItem("song.m4a", .audio)
        #expect(PreviewPolicy.showsLive(paper, representation: .content))
        #expect(!PreviewPolicy.showsLive(paper, representation: .icon))
        #expect(!PreviewPolicy.showsLive(paper, representation: nil))
        #expect(!PreviewPolicy.showsLive(data, representation: .content))
        #expect(!PreviewPolicy.showsLive(song, representation: .content))
    }

    /// Network-capable and unknown files reach neither Quick Look's thumbnailer through the path
    /// every tile, deck card, backdrop and hero takes, nor a live preview.
    @MainActor @Test func excludedFilesStayIcons() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "excluded-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let excluded = ["page.html", "art.svg", "letter.eml", "link.webloc", "saved.webarchive", "mystery.bin"]
        for name in excluded + ["notes.txt"] { try Data("x".utf8).write(to: dir.appending(path: name)) }
        let items = try await FolderIndex(dir, zone: .gmt).scan()
        let spy = SourceSpy()
        let picture = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let sources = ThumbnailSources(content: { url, _ in await spy.asked(content: url); return picture },
                                       icon: { _, _ in await spy.askedIcon(); return picture })
        let m = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in nil },
                            thumbnails: Thumbnails(decoder: { await Thumbnails.render($0, edge: $1, sources: sources) }))
        m.replace(items)
        for item in items {
            let thumbnail = await m.thumbnail(item)
            let live = PreviewPolicy.showsLive(item, representation: thumbnail?.representation)
            if excluded.contains(item.name) {
                #expect(thumbnail?.representation == .icon, "\(item.name)")
                #expect(!live, "\(item.name)")
            } else {
                #expect(thumbnail?.representation == .content && live, "\(item.name)")
            }
        }
        #expect(await spy.content == ["notes.txt"])
        #expect(await spy.icons == excluded.count)
    }

    /// An RTFD in a subfolder, opened directly, opens that subfolder with it in the deck.
    @MainActor @Test func aNestedRTFDOpensSelected() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "rtfd-\(UUID().uuidString)")
        let letter = base.appending(path: "Album/Letter.rtfd")
        try FileManager.default.createDirectory(at: letter, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data(#"{\rtf1 hi}"#.utf8).write(to: letter.appending(path: "TXT.rtf"))
        try Data("x".utf8).write(to: base.appending(path: "Album/notes.txt"))
        let m = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in nil })
        m.receive(OpenRequest(letter))
        defer { m.stop() }
        for _ in 0..<300 where !(m.onStage && m.selectedID == "Letter.rtfd") { try await Task.sleep(for: .milliseconds(10)) }
        #expect(m.folder?.lastPathComponent == "Album")
        #expect(m.onStage && m.selectedID == "Letter.rtfd" && m.selected?.kind == .document)
        #expect(!m.items.contains { $0.id.contains("TXT.rtf") })
    }

    /// I on an open deck that fell back to another section pins it, as the context menu's Info
    /// does: the item being read stays when the section asked for comes back.
    @MainActor @Test func infoOnAFallbackDeckPinsIt() {
        let song = sectionItem("song.m4a", .audio, day: 1), photo = sectionItem("photo.jpg", .still, day: 1)
        let m = sectionModel([song])
        m.preferences.info = false
        m.activate(song)
        #expect(m.filter == .music && m.onStage)
        // The song goes; the deck falls back to the photo, still asking for Music.
        m.replace([photo])
        #expect(m.selected == photo && m.onStage && m.requestedFilter != m.filter)
        m.toggleInfo()
        #expect(m.preferences.info && m.requestedFilter == m.filter)
        // The song comes back in the next batch: the photo stays open, the song isn't presented.
        m.replace([photo, song])
        #expect(m.selected == photo && m.onStage && m.filter != .music)
        #expect(m.playback.item?.id != song.id)
        // I again hides Info, a plain toggle on the open deck.
        m.toggleInfo()
        #expect(!m.preferences.info && m.selected == photo)
    }
}
