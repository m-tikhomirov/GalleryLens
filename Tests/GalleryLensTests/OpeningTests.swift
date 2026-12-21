import AppKit
import Foundation
import MediaIndex
import Testing
@testable import GalleryLens

@Suite struct OpeningTests {
    /// The Full Screen menu for an item still opening (its section sorting) opens it in full
    /// screen, keeping a step taken on it.
    @MainActor @Test func fullScreenWaitsForAnOpeningItem() async throws {
        let m = bigModel()
        defer { m.stop() }
        let photo = file("photo.jpg", day: 1)
        let papers = (0..<1_200).map { file(String(format: "paper %04d.pdf", $0), .document, day: 2) }
        m.replace([photo] + papers)
        m.activate(papers[500])
        m.step(1)
        m.openFullScreen()
        try await settle(m)
        #expect(m.onStage && m.selected == papers[501] && m.fullScreen)
    }

    /// Opening an item in a section still sorting opens it on that section's deck once sorted;
    /// a step taken before then is taken there.
    @MainActor @Test func aStepBeforeTheSortLandsIsKept() async throws {
        let m = bigModel()
        defer { m.stop() }
        let photo = file("photo.jpg", day: 1)
        let papers = (0..<1_200).map { file(String(format: "paper %04d.pdf", $0), .document, day: 2) }
        m.replace([photo] + papers)
        m.activate(photo)
        m.activate(papers[500])
        m.step(1)
        try await settle(m)
        #expect(m.filter == .documents && m.onStage && m.selected == papers[501])
        #expect(m.stageItems.count == 1_200)

        // The same through the keyboard, from the gallery: → and I wait for it; Esc lets it go.
        m.closeStage()
        m.setFilter(.gallery)
        try await settle(m)
        m.preferences.info = false
        m.activate(papers[700])
        #expect(m.key(keyDown(124)) && m.key(keyDown(124)) && m.key(keyDown(34, "i")))
        try await settle(m)
        #expect(m.onStage && m.selected == papers[702] && m.preferences.info)
        m.closeStage()
        m.setFilter(.gallery)
        try await settle(m)
        m.activate(papers[10])
        #expect(m.key(keyDown(53, "\u{1b}")))
        try await settle(m)
        #expect(!m.onStage && m.opening == nil)
    }

    /// A queued open that's superseded (another section asked for) or whose item is gone never
    /// opens later, nor keeps the steps taken afterwards.
    @MainActor @Test func aSupersededOpenIsLetGo() async throws {
        let m = bigModel()
        defer { m.stop() }
        let photos = [file("a.jpg", day: 1), file("b.jpg", day: 1)]
        let papers = (0..<1_200).map { file(String(format: "paper %04d.pdf", $0), .document, day: 2) }
        m.replace(photos + papers)
        m.activate(papers[500])
        m.setFilter(.gallery)
        try await settle(m)
        #expect(m.opening == nil && m.filter == .gallery && !m.onStage)
        m.activate(photos[0])
        m.step(1)
        #expect(m.onStage && m.selected == photos[1])
        // Its item gone in a publication: let go.
        m.closeStage()
        m.activate(papers[600])
        m.replace(photos + papers.filter { $0 != papers[600] })
        try await settle(m)
        #expect(m.opening == nil && !m.onStage)
    }

    /// Opening (or Info on) an item whose own pin commits a pending publication that drops it: it
    /// doesn't open; the stage never shows an empty selection.
    @MainActor @Test func anItemGoneWithThePinDoesNotOpen() {
        let m = bigModel()
        defer { m.stop() }
        let a = file("a.pdf", .document, day: 1), b = file("b.pdf", .document, day: 1)
        m.replace([a, b])
        #expect(m.filter == .documents && m.requestedFilter == .gallery)
        let photos = (0..<1_200).map { file(String(format: "p%04d.jpg", $0), day: 2) }
        m.replace([b] + photos)
        m.activate(a)
        #expect(!m.onStage && m.opening == nil && m.selected == b && m.filter == .documents)
        m.replace([a, b])
        m.replace([b] + photos)
        m.info(a)
        #expect(!m.onStage && m.opening == nil && m.selected == b)
    }

    /// An unreadable photo that its own pin's commit removes neither opens nor offers Open With;
    /// the selection stays as the commit left it.
    @MainActor @Test func aGoneUnreadableItemStaysClosed() {
        let m = bigModel()
        defer { m.stop() }
        var broken = file("A.jpg", day: 1)
        var metadata = broken.metadata
        metadata.failure = "unreadable"
        broken = MediaItem(id: broken.id, primary: MediaFile(stamp: broken.primary.stamp, metadata: metadata))
        let b = file("B.jpg", day: 2), paper = file("paper.pdf", .document, day: 3)
        m.replace([broken, b, paper])
        m.setFilter(.all)
        m.replace([broken, b])
        m.replace([b] + (0..<1_200).map { file(String(format: "d%04d.pdf", $0), .document, day: 4) })
        m.activate(broken)
        #expect(!m.onStage && m.selected == b && m.opening == nil)
    }
}
