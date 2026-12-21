import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct GalleryGeometryTests {
    @Test func indexedColumnsMatchTheOriginalWindowAtEveryDepth() {
        let aspects: [CGFloat] = (0..<5_000).map { [0.15, 1.2, 3.5, 1, 0.8, 0.6, 1.8][$0 % 7] }
        for columns in [4, 5] {
            let grid = Masonry(aspects: aspects, width: 1234, columns: columns)
            let drift = GalleryGeometry.drift
            for column in 0..<columns {
                #expect(grid.indices(in: column, window: nil, drift: drift).isEmpty)
                let sameColumn = grid.slots.filter { $0.column == column }
                for start in [-5000, -drift, 0, 400, grid.height / 2, grid.height, grid.height + 50] {
                    let window = start...(start + 2800)
                    let expected = sameColumn.filter {
                        $0.rect.maxY + drift >= window.lowerBound && $0.rect.minY - drift <= window.upperBound
                    }
                    let actual = grid.indices(in: column, window: window, drift: drift)
                    #expect(Array(actual) == expected.map(\.index))
                }
                let edge = sameColumn[4].rect.maxY + drift
                #expect(grid.indices(in: column, window: edge...edge, drift: drift).first == sameColumn[4].index)
            }
        }
    }

    /// The masonry ends where its lowest tile is drawn, its column's depth scale applied.
    @Test func masonryEndsAtItsLowestTile() {
        let pattern: [CGFloat] = [1, 2, 1, 1, 2]
        let aspects = Array(repeatElement(pattern, count: 100).joined())
        let masonry = Masonry(aspects: aspects, width: 770, columns: 4)
        let lowest = masonry.slots.map { $0.rect.maxY }.max() ?? 0
        #expect(masonry.height == lowest)
        #expect(masonry.slots.count == 500)
        // Every tile lies inside the grid it reports.
        #expect(masonry.slots.allSatisfy { $0.rect.minX >= 0 && $0.rect.maxX <= 770 && $0.rect.maxY <= masonry.height })
    }

    /// Coming back from the deck scrolls only as far as needed, and a check after landing agrees
    /// with the jump: a tile taller than the view no longer flips between its top and bottom.
    @MainActor @Test func revealSettles() {
        func settles(_ top: CGFloat, _ bottom: CGFloat, from offset: CGFloat, viewport: CGFloat = 600) -> CGFloat {
            let first = GalleryGeometry.reveal(top: top, bottom: bottom, offset: offset, viewport: viewport)
            #expect(GalleryGeometry.reveal(top: top, bottom: bottom, offset: first, viewport: viewport) == first)
            return first
        }
        // A tall tile: brought in by its top from either side, left alone once its top shows or it fills the view.
        #expect(settles(1000, 2000, from: 0) == 976)
        #expect(settles(1000, 2000, from: 2600) == 976)
        #expect(settles(1000, 2000, from: 800) == 800)
        #expect(settles(1000, 2000, from: 1200) == 1200)
        // A tile that fits: untouched when whole, else just far enough with the margin.
        #expect(settles(1000, 1200, from: 700) == 700)
        #expect(settles(1000, 1200, from: 0) == 624)
        #expect(settles(1000, 1200, from: 1100) == 976)
    }

    /// What counts as on screen for a deal is where tiles are drawn: a deep column's scroll drift
    /// can carry a tile out past the bottom, or in from above.
    @MainActor @Test func dealsSeeTilesWhereTheyAreDrawn() {
        // Five columns, sixty square tiles; columns 1 and 3 hang at depth 2. A deep tile far down
        // its column, so the column's top is well above the screen and drifts the full 24 pt down.
        let masonry = Masonry(aspects: Array(repeating: 1, count: 60), width: 1_000, columns: 5)
        let deep = masonry.slots.first { $0.depth == 2 && $0.rect.minY > 1_000 }!
        let items = (0..<60).map { i -> MediaItem in
            let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/t\(i).jpg"), size: 1, modified: nil, created: nil, inode: UInt64(i))
            return MediaItem(id: "t\(i)", primary: MediaFile(stamp: stamp, metadata: Metadata(kind: .still)))
        }
        let deepID = items[deep.index].id
        let screen = CGSize(width: 1_096, height: 600)
        // The group starts far above the viewport, so deep columns drift down by the full 24 pt.
        func origin(placingDeepTopAt y: CGFloat, offset: CGFloat) -> CGPoint {
            CGPoint(x: 0, y: y + offset - 66 - deep.rect.minY)
        }
        // Its top 10 pt above the bottom edge as laid out: drawn 14 pt below it, so not on screen.
        let offset: CGFloat = 5_000
        let below = GalleryGeometry.drawnTiles([(items, origin(placingDeepTopAt: 590, offset: offset), masonry)], offset: offset,
                                           screen: screen, pointer: .zero, still: false)
        #expect(!below.contains { $0.id == deepID })
        // Its bottom 10 pt above the top edge as laid out: drawn 14 pt into the screen, so on it.
        let above = GalleryGeometry.drawnTiles([(items, origin(placingDeepTopAt: -10 - deep.rect.height, offset: offset), masonry)],
                                           offset: offset, screen: screen, pointer: .zero, still: false)
        #expect(above.contains { $0.id == deepID })
        // Under Reduce Motion nothing drifts: laid out is drawn.
        let still = GalleryGeometry.drawnTiles([(items, origin(placingDeepTopAt: 590, offset: offset), masonry)], offset: offset,
                                           screen: screen, pointer: .zero, still: true)
        #expect(still.contains { $0.id == deepID })
    }

    /// The tiles built in a group cover what's on screen and a screenful either side, wherever in
    /// its page the view is.
    @Test func theBuiltRangeCoversAScreenEachSide() {
        let viewport: CGFloat = 600
        for originY: CGFloat in [0, 350, 2_000] {
            for offset in stride(from: CGFloat(0), through: 3_000, by: 37) {
                let page = Int(offset / GalleryGeometry.pageHeight)
                let range = GalleryGeometry.buildRange(page: page, originY: originY, viewport: viewport)
                let screenTop = offset - GalleryGeometry.top - originY
                #expect(range.lowerBound <= screenTop - viewport && range.upperBound >= screenTop + viewport * 2,
                        "offset \(offset), origin \(originY): \(range)")
            }
        }
    }

    /// A header shows its ring while its grid is within a screenful or two of the view, counting
    /// the header's own margin; not three screens away.
    @Test func aHeaderNearTheViewShowsItsRing() {
        let viewport: CGFloat = 600, top = GalleryGeometry.top, margin = GalleryGeometry.headerMargin
        #expect(GalleryGeometry.isNear(page: 0, originY: 300, viewport: viewport))
        // Just within the margin above the built range, and just beyond it.
        #expect(GalleryGeometry.isNear(page: 5, originY: 2_000 - top - viewport - margin, viewport: viewport))
        #expect(!GalleryGeometry.isNear(page: 5, originY: 2_000 - top - viewport - margin - 1, viewport: viewport))
        // Below: within two screens and a page past the view's top, and three screens past.
        #expect(GalleryGeometry.isNear(page: 0, originY: GalleryGeometry.pageHeight + viewport * 2 - top + margin, viewport: viewport))
        #expect(!GalleryGeometry.isNear(page: 0, originY: viewport * 3 + GalleryGeometry.pageHeight, viewport: viewport))
    }

    /// Where a tile is drawn is its place moved as its column is: the pointer's lift and the
    /// scroll's drift for its depth, as MasonryGrid and ScrollDrift apply them, and neither under
    /// Reduce Motion.
    @Test func columnsDriftAsTheyAreDrawn() {
        let rect = CGRect(x: 10, y: 200, width: 100, height: 80), pointer = CGPoint(x: 0.5, y: -0.8)
        let placed = rect.offsetBy(dx: GalleryGeometry.gutter, dy: GalleryGeometry.top - 300)
        for depth in 0...2 {
            let d = CGFloat(depth)
            let lift = Masonry.lift(depth: d, pointer: pointer)
            let columnTop = 150 + GalleryGeometry.top - 300 + lift.height
            let drift = Masonry.drift(depth: d, columnTop: columnTop, limit: GalleryGeometry.drift)
            let drawn = GalleryGeometry.drawn(rect, depth: depth, originY: 150, offset: 300, pointer: pointer, still: false)
            #expect(drawn == placed.offsetBy(dx: lift.width, dy: lift.height + drift))
            #expect(GalleryGeometry.drawn(rect, depth: depth, originY: 150, offset: 300, pointer: pointer, still: true) == placed)
        }
        // The lift grows with depth; the drift never passes its limit a level, either way.
        #expect(Masonry.lift(depth: 2, pointer: CGPoint(x: 1, y: 1)) == CGSize(width: -21, height: -15))
        #expect(Masonry.drift(depth: 2, columnTop: 10_000, limit: 12) == -24 && Masonry.drift(depth: 2, columnTop: -10_000, limit: 12) == 24)
        #expect(Masonry.drift(depth: 0, columnTop: 10_000, limit: 12) == 0)
    }

    /// The very top or the end: from afar a jump goes first to a screen short of it, from within a
    /// screen it starts where it is, and under Reduce Motion it goes all the way at once.
    @Test func theEdgeIsApproachedFromAScreenAway() {
        func approach(top: Bool, from offset: CGFloat, still: Bool = false) -> (goal: CGFloat, near: CGFloat) {
            GalleryGeometry.edgeApproach(top: top, offset: offset, maxOffset: 10_000, viewport: 600, still: still)
        }
        #expect(approach(top: false, from: 5_000) == (10_000, 9_400))
        #expect(approach(top: true, from: 5_000) == (0, 600))
        #expect(approach(top: false, from: 9_800) == (10_000, 9_800))
        #expect(approach(top: true, from: 300) == (0, 300))
        #expect(approach(top: false, from: 10_000) == (10_000, 10_000))
        #expect(approach(top: false, from: 5_000, still: true) == (10_000, 10_000))
        #expect(approach(top: true, from: 5_000, still: true) == (0, 0))
    }
}
