import AppKit
import Foundation
import MediaIndex
import Testing
@testable import GalleryLens

@Suite struct GalleryScrollerTests {
    /// One group of eight photos, laid out four across and measured with its grid at `originY`,
    /// in a viewport 600 tall at offset 0 with the content ending at `maxOffset`.
    @MainActor private func laidOut(originY: CGFloat?, maxOffset: CGFloat = 1_000) -> (GalleryScroller, ViewerModel) {
        let model = sectionModel((0..<8).map { sectionItem("p\($0).jpg", .still) })
        let scroller = GalleryScroller(model: model)
        for section in model.sections {
            _ = scroller.layout(section, width: 1_000, columns: 4, revision: model.contentRevision)
            if let originY {
                scroller.measuredGrid(section.id, frame: CGRect(x: 0, y: originY, width: 1_000, height: 400), revision: model.contentRevision)
            }
        }
        scroller.scrolled(from: .init(offset: 0, maxOffset: 0, height: 0, width: 0),
                          to: .init(offset: 0, maxOffset: maxOffset, height: 600, width: 1_096))
        return (scroller, model)
    }

    /// Setting the same place twice is no change to SwiftUI, so a repeat goes half a point off.
    @MainActor @Test func aRepeatedPlaceIsNudgedHalfAPoint() {
        let (scroller, _) = laidOut(originY: 0)
        scroller.snap(to: 300)
        #expect(scroller.position.y == 300)
        scroller.snap(to: 300)
        #expect(scroller.position.y == 299.5)
        scroller.snap(to: 0)
        scroller.snap(to: 0)
        #expect(scroller.position.y == 0.5)
    }

    /// A place SwiftUI has already been told isn't told again (a quarter point counts as the
    /// same); a new one is, at once.
    @MainActor @Test func aPlaceSwiftUIHasIsNotToldAgain() {
        let (scroller, _) = laidOut(originY: 0)
        scroller.wheel.rested?(200)
        #expect(scroller.position.y == 200)
        // As if SwiftUI had moved on its own since: a repeat of what it was told leaves it be.
        scroller.position.scrollTo(y: 50)
        scroller.wheel.rested?(200.2)
        #expect(scroller.position.y == 50)
        scroller.wheel.rested?(260)
        #expect(scroller.position.y == 260)
    }

    /// A seek never sends the view past either end: clamped to the content's end when it's known,
    /// to the top either way; and an anchorless seek whose tile already shows leaves the view be.
    @MainActor @Test func destinationsStayInsideTheContent() {
        let (far, farModel) = laidOut(originY: 3_000)
        far.reveal(farModel.sections[0].items[5].id)
        #expect(far.position.y == 1_000)
        let (unknown, unknownModel) = laidOut(originY: 3_000, maxOffset: 0)
        unknown.reveal(unknownModel.sections[0].items[5].id)
        #expect((unknown.position.y ?? 0) > 2_000)
        let (near, nearModel) = laidOut(originY: 100)
        near.show(tile: nearModel.sections[0].items[0].id)
        #expect(near.position.y == nil)
    }

    /// A seek asked for before its group is laid out waits, and lands once the group is; a newer
    /// one voids it.
    @MainActor @Test func aSeekBeforeItsGroupIsLaidOutLandsWhenItIs() {
        let (scroller, model) = laidOut(originY: nil)
        let section = model.sections[0]
        scroller.reveal(section.items[5].id)
        #expect(scroller.position.y == nil && scroller.queue.parked?.id == section.items[5].id)
        scroller.measuredGrid(section.id, frame: CGRect(x: 0, y: 3_000, width: 1_000, height: 400), revision: model.contentRevision)
        scroller.originsChanged()
        #expect(scroller.position.y == 1_000 && scroller.queue.parked == nil)

        let (other, otherModel) = laidOut(originY: nil)
        let items = otherModel.sections[0].items
        other.reveal(items[5].id)
        other.reveal(items[6].id)
        #expect(other.queue.parked?.id == items[6].id)
    }

    /// Nothing the scroller starts keeps it alive once its gallery lets go: a seek waiting for
    /// its group, a jump's landing check, a glide waiting to start, a resize's retake of a
    /// change of order still sorting, and the drivers' callbacks.
    @MainActor @Test func aScrollerLetsGo() async throws {
        weak var gone: GalleryScroller?
        weak var goneDeal: GalleryDeal?
        do {
            let (scroller, model) = laidOut(originY: nil)
            let section = model.sections[0]
            scroller.reveal(section.items[5].id)
            scroller.measuredGrid(section.id, frame: CGRect(x: 0, y: 3_000, width: 1_000, height: 400), revision: model.contentRevision)
            scroller.originsChanged()
            scroller.reveal(section.items[6].id)
            scroller.captureForDeal()
            #expect(scroller.deal.snapshot != nil)
            scroller.deal.resized()
            // Last: the capture stops the motions, a pending glide among them.
            scroller.wheel.glide(to: 400, in: NSScrollView(), after: .milliseconds(300))
            gone = scroller
            goneDeal = scroller.deal
        }
        #expect(gone == nil && goneDeal == nil)
        try await Task.sleep(for: .milliseconds(400))
        #expect(gone == nil && goneDeal == nil)
    }
}
