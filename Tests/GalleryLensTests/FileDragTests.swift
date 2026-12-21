import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex
@testable import GalleryLens

@Suite struct FileDragTests {
    /// A drag's picture is its type's icon, never the file's own (a page, a link or a bundle can
    /// supply one), and the open song's controls keep their presses from export and swipe alike.
    @MainActor @Test func dragsDrawTypesAndSpareSongControls() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "drag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appending(path: "Notes.pages"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["page.html", "link.webloc", "IMG_1.HEIC", "IMG_1.MOV"] { try Data("x".utf8).write(to: dir.appending(path: name)) }
        func file(_ name: String, _ kind: Kind, package: Bool = false, motion: String? = nil) -> MediaItem {
            let stamp = FileStamp(url: dir.appending(path: name), size: 1, modified: nil, created: nil, inode: 1, isPackage: package)
            let clip = motion.map { MediaFile(stamp: FileStamp(url: dir.appending(path: $0), size: 1, modified: nil, created: nil, inode: 2),
                                              metadata: Metadata(kind: .video)) }
            return MediaItem(id: name, primary: MediaFile(stamp: stamp, metadata: Metadata(kind: kind)), motion: clip)
        }
        var drawn = [String]()
        let source = FileDragSource.Source()
        source.icon = { drawn.append($0.identifier); return NSImage(size: CGSize(width: 8, height: 8)) }
        for item in [file("page.html", .other), file("link.webloc", .other), file("Notes.pages", .document, package: true),
                     file("IMG_1.HEIC", .live, motion: "IMG_1.MOV")] {
            source.files = FileDragSource.files(item)
            let dragged = source.draggingItems(at: .zero)
            #expect(dragged.compactMap { ($0.item as? NSURL) as URL? } == item.urls)
        }
        // A package is drawn by the type the file system declares for it, not a made-up one.
        let pages = try #require(Classifier.contentType(dir.appending(path: "Notes.pages"), isPackage: true))
        #expect(!pages.isDynamic)
        #expect(drawn == [UTType.html.identifier, "com.apple.web-internet-location", pages.identifier,
                          UTType.heic.identifier, UTType.quickTimeMovie.identifier])

        // The song's panel sits in the card's lower part, in the window's SwiftUI space.
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let content = try #require(window.contentView)
        source.frame = content.bounds
        content.addSubview(source)
        let m = sectionModel([sectionItem("song.m4a", .audio)])
        m.musicPanelFrame = CGRect(x: 40, y: 200, width: 320, height: 80)
        source.files = [(dir.appending(path: "page.html"), .html)]
        source.keepOut = { m.musicPanelContains($0) }
        let panel = CGPoint(x: 200, y: 240), art = CGPoint(x: 200, y: 100)
        // Window points have their origin at the bottom.
        #expect(!source.pressBegins(at: CGPoint(x: panel.x, y: content.bounds.height - panel.y)))
        #expect(source.pressBegins(at: CGPoint(x: art.x, y: content.bounds.height - art.y)))
        #expect(m.dragOnControls(panel) && !m.dragOnControls(art))
    }
}
