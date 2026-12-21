import AppKit
import ImageIO
import MediaIndex
import SwiftUI
import Testing
@testable import GalleryLens

@Suite struct DeckLayoutTests {
    @Test func fullScreenFitsTheWholePicture() {
        var metadata = Metadata(kind: .still)
        (metadata.width, metadata.height) = (500, 10_000)
        let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/tall.png"), size: 1, modified: nil, created: nil, inode: 1)
        let tall = MediaItem(id: "tall.png", primary: MediaFile(stamp: stamp, metadata: metadata))
        let layout = DeckLayout(canvas: CGSize(width: 1400, height: 900), info: false, playing: false, full: true)
        #expect(layout.frontSize(for: tall) == CGSize(width: 45, height: 900))
        // A fractional fit stays fractional rather than rounding up past the screen's height.
        let taller = DeckLayout(canvas: CGSize(width: 1400, height: 910), info: false, playing: false, full: true)
        #expect(taller.frontSize(for: tall) == CGSize(width: 45.5, height: 910))
    }

    /// A document in full screen gets the whole screen for Quick Look to fit its own pages: a
    /// receipt-shaped first page doesn't squeeze it into a strip, nor a text page into a column.
    /// Out of full screen, and for photos, the stable shapes stay.
    @Test func fullScreenDocumentsTakeTheScreen() {
        func item(_ name: String, _ kind: Kind, _ w: Int, _ h: Int) -> MediaItem {
            var metadata = Metadata(kind: kind)
            (metadata.width, metadata.height) = (w, h)
            let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/\(name)"), size: 1, modified: nil, created: nil, inode: 1)
            return MediaItem(id: name, primary: MediaFile(stamp: stamp, metadata: metadata))
        }
        let receipt = item("receipt.pdf", .document, 100, 1000), notes = item("notes.txt", .document, 1000, 1414)
        let full = DeckLayout(canvas: CGSize(width: 1440, height: 900), info: false, playing: false, full: true)
        #expect(full.frontSize(for: receipt) == CGSize(width: 1440, height: 900))
        #expect(full.frontSize(for: notes) == CGSize(width: 1440, height: 900))
        #expect(full.frontSize(for: item("tall.png", .still, 100, 1000)) == CGSize(width: 90, height: 900))
        let deck = DeckLayout(canvas: CGSize(width: 1440, height: 900), info: false, playing: false)
        #expect(deck.frontSize(for: receipt).width < deck.frontSize(for: receipt).height / 5)
        #expect(deck.neighborSize(for: notes, front: CGSize(width: 500, height: 700)).height == 700)
    }

    /// Beside Info, a document's whole live preview stays clear of the panel, at the smallest
    /// window too; a photo still tucks its edge under it.
    @Test func infoKeepsClearOfDocuments() {
        func item(_ name: String, _ kind: Kind, _ w: Int, _ h: Int) -> MediaItem {
            var metadata = Metadata(kind: kind)
            (metadata.width, metadata.height) = (w, h)
            let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/\(name)"), size: 1, modified: nil, created: nil, inode: 1)
            return MediaItem(id: name, primary: MediaFile(stamp: stamp, metadata: metadata))
        }
        for canvas in [CGSize(width: 860, height: 600), CGSize(width: 1440, height: 900)] {
            let layout = DeckLayout(canvas: canvas, info: true, playing: false)
            for (subject, reach) in [(item("paper.pdf", .document, 420, 595), CGFloat(-16)),
                                     (item("receipt.pdf", .document, 100, 1000), -16),
                                     (item("song.m4a", .audio, 1000, 1000), -16),
                                     (item("photo.jpg", .still, 1500, 1000), DeckLayout.overlap)] {
                let front = layout.frontSize(for: subject)
                let trailing = layout.frontX(item: subject) + front.width / 2
                let panelLeading = layout.panelX(front: front, item: subject) - layout.panelWidth / 2
                #expect(abs(trailing - reach - panelLeading) < 0.001, "\(subject.id) at \(canvas.width)")
                let leading = layout.frontX(item: subject) - front.width / 2
                #expect(leading >= 0)
                #expect(panelLeading + layout.panelWidth <= canvas.width)
                // The pager never sits on the card: beside it in its gutter, or one line above it.
                if layout.pagerBeside(front: front, item: subject) {
                    #expect(leading >= DeckLayout.pagerGutter, "\(subject.id) at \(canvas.width)")
                } else {
                    #expect(layout.centerY - front.height / 2 > DeckLayout.pagerBand.upperBound, "\(subject.id) at \(canvas.width)")
                }
            }
        }
        // The narrow window with Info is the one that moves it to the top for a page.
        let narrow = DeckLayout(canvas: CGSize(width: 860, height: 600), info: true, playing: false)
        let paper = item("paper.pdf", .document, 420, 595)
        #expect(!narrow.pagerBeside(front: narrow.frontSize(for: paper), item: paper))
        let wide = DeckLayout(canvas: CGSize(width: 1440, height: 900), info: true, playing: false)
        #expect(wide.pagerBeside(front: wide.frontSize(for: paper), item: paper))
        // In between, the page leaves just the gutter: the column, sized below, fits it.
        let middle = DeckLayout(canvas: CGSize(width: 1280, height: 900), info: true, playing: false)
        #expect(middle.pagerBeside(front: middle.frontSize(for: paper), item: paper))
    }

    /// The tall pager keeps to its column whatever the position: "1000" and up shrink to fit
    /// rather than reach past it onto the card.
    @MainActor @Test func thePagerKeepsToItsColumn() {
        for (index, count) in [(2, 28), (999, 1200), (9998, 12000)] {
            for compact in [false, true] {
                let host = NSHostingController(rootView: DeckPager(index: index, count: count, heading: "WED, 30 SEP", compact: compact))
                let size = host.sizeThatFits(in: CGSize(width: 1000, height: 800))
                #expect(size.width <= DeckLayout.pagerColumn + 0.5, "\(index + 1) compact \(compact): \(size.width)")
            }
        }
    }
}
