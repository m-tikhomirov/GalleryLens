import AppKit
import MediaIndex
import Testing
@testable import GalleryLens

@Suite struct StageTests {
    @Test @MainActor func stageNavigation() async throws {
        let reader = Recorder()
        let deck = PhotoDeck { await reader.image($0) }
        let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: deck)
        let items = (0..<8).map { makePhoto($0) }
        model.replace(items)
        model.activate(items[2])
        for _ in 0..<50 where deck.images.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.onStage && model.position == 2 && model.carousel.entries.map(\.item) == Array(items[1...3]))
        #expect(Set(deck.images.keys) == Set(items[1...3].map(\.id)))
        let before = deck.images[items[3].id]
        let start = ContinuousClock.now
        model.step(1)
        #expect(model.selectedID == items[3].id && deck.images[items[3].id] === before)
        #expect(start.duration(to: .now) < .milliseconds(150))
        #expect(deck.images[items[1].id] == nil)
        model.actualSize()
        for _ in 0..<50 where !(await reader.calls.contains { $0.edge == 5000 }) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await reader.calls.filter { $0.edge == 5000 }.count == 1)
        model.fit()
        model.step(-1)
        #expect(model.position == 2)
        #expect(model.stageOrigin == items[2].id)
        model.markFailed(items[2])
        #expect(model.playback.item == nil)
        model.closeStage()
        #expect(!model.onStage && deck.images.isEmpty && model.selectedID == items[2].id)
    }

    @Test func zoomAndStrategy() {
        let item = makePhoto(1)
        let display = PhotoRequest(item, displayEdge: 1600, hdr: true, full: false)
        #expect(display.edge == 1600 && display.hdr)
        #expect(PhotoRequest.displayEdge(for: item, in: CGSize(width: 700, height: 5000)) == 700)
        #expect(PhotoRequest.displayEdge(for: item, in: CGSize(width: 5000, height: 600)) == 1000)
        let full = PhotoRequest(item, displayEdge: 1600, hdr: false, full: true)
        #expect(full.edge == 5000 && !full.hdr)
        var zoom = ZoomState(pixels: CGSize(width: 5000, height: 3000), card: CGSize(width: 1000, height: 600),
                             canvas: CGSize(width: 1400, height: 900), backing: 2)
        #expect(zoom.fitRatio == 0.4)
        zoom.set(1, anchor: CGPoint(x: 100, y: 0))
        #expect(zoom.offset.width == -150 && zoom.size.width == 2500)
        zoom.pan(to: CGSize(width: 8000, height: -8000))
        #expect(zoom.offset == CGSize(width: 550, height: -300))
        zoom.set(9)
        #expect(zoom.scale == 4)
        zoom.set(0.2)
        #expect(!zoom.active && zoom.offset == .zero)
        #expect(PlayerKind(.still) == .none && PlayerKind(.other) == .none && PlayerKind(.audio) == .audio)
        #expect(PlayerKind(.live) == .live && PlayerKind(.video) == .video)
    }

    @Test @MainActor func liveCopy() {
        let a = makePhoto(1), b = makePhoto(2)
        let item = MediaItem(id: a.id, primary: a.primary, motion: b.primary, pairing: .identifier)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        ViewerModel(preferences: Preferences(ephemeral: true)).copyFiles(item, to: board)
        #expect(board.pasteboardItems?.count == 2)
    }

    @Test func carouselNeighbors() {
        let items = (0..<8).map { makePhoto($0) }
        let first = MediaCarousel(items, selectedID: items.first?.id)
        #expect(first.entries.map(\.item) == [items[7], items[0], items[1]])
        let last = MediaCarousel(items, selectedID: items.last?.id)
        #expect(last.entries.map(\.item) == [items[6], items[7], items[0]])
        for size in 0...2 {
            let subset = Array(items.prefix(size))
            let small = MediaCarousel(subset, selectedID: subset.last?.id)
            #expect(small.entries.map(\.item) == subset)
            #expect(small.entries.last?.offset == (size == 0 ? nil : 0))
        }
    }
}
