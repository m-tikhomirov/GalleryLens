import AppKit
import Foundation
import MediaIndex
import Testing
@testable import GalleryLens

@Suite struct TileFramesTests {
    /// A tile's frame belongs to its newest view and to the layout showing: a late report from an
    /// older layout (a provisional one, say), from an older view, or from a view that has left
    /// changes nothing, even for a tile not reported anew yet.
    @MainActor @Test func framesBelongToTheNewestView() {
        let m = bigModel()
        defer { m.stop() }
        let old = CGRect(x: 0, y: 0, width: 10, height: 10), new = CGRect(x: 0, y: 500, width: 10, height: 10)
        m.replace([file("a.jpg"), file("b.jpg")])
        let first = m.contentRevision
        #expect(m.registerFrame("a.jpg", new, serial: 2, revision: first))
        #expect(!m.registerFrame("a.jpg", old, serial: 1, revision: first) && m.frames["a.jpg"] == new)
        #expect(!m.releaseFrame("a.jpg", serial: 1) && m.frames["a.jpg"] == new)
        #expect(m.releaseFrame("a.jpg", serial: 2) && m.frames["a.jpg"] == nil)
        // After it has left, neither its own late report nor an older view's counts; a new view's does.
        #expect(!m.registerFrame("a.jpg", old, serial: 2, revision: first) && !m.registerFrame("a.jpg", old, serial: 1, revision: first))
        #expect(m.registerFrame("a.jpg", new, serial: 3, revision: first) && m.frames["a.jpg"] == new)
        // A commit: the old layout's late reports are refused, a tile never reported anew included.
        m.replace([file("a.jpg"), file("b.jpg"), file("c.jpg")])
        let second = m.contentRevision
        #expect(second > first)
        #expect(!m.registerFrame("c.jpg", old, serial: 9, revision: first) && m.frames["c.jpg"] == nil)
        #expect(!m.registerFrame("b.jpg", old, serial: 7, revision: first) && m.frames["b.jpg"] == nil)
        // One view across both layouts (a tile that kept its identity): its report from the layout
        // showing is taken, a delayed one from the older layout is not.
        #expect(m.registerFrame("b.jpg", new, serial: 7, revision: second))
        #expect(!m.registerFrame("b.jpg", old, serial: 7, revision: first) && m.frames["b.jpg"] == new)
        // A tile scrolled away and back, in the same layout: its view leaves (7), comes back with a
        // new claim (8) and its cached frame, a late report from its earlier appearance (7) is
        // refused, and it can leave again.
        #expect(m.releaseFrame("b.jpg", serial: 7) && m.frames["b.jpg"] == nil)
        #expect(m.registerFrame("b.jpg", new, serial: 8, revision: second) && m.frames["b.jpg"] == new)
        #expect(!m.registerFrame("b.jpg", old, serial: 7, revision: second) && m.frames["b.jpg"] == new)
        #expect(m.releaseFrame("b.jpg", serial: 8) && m.frames["b.jpg"] == nil)
        // A view measured in one layout, kept through a commit, leaving before its first report in the
        // new one: that late report never lands; its reappearance's fresh claim does.
        m.replace([file("a.jpg"), file("b.jpg"), file("c.jpg"), file("d.jpg")])
        let third = m.contentRevision
        #expect(m.registerFrame("d.jpg", old, serial: 20, revision: third))
        m.replace([file("a.jpg"), file("b.jpg"), file("c.jpg"), file("d.jpg"), file("e.jpg")])
        let fourth = m.contentRevision
        #expect(m.releaseFrame("d.jpg", serial: 20) && m.frames["d.jpg"] == nil)
        #expect(!m.registerFrame("d.jpg", new, serial: 20, revision: fourth) && m.frames["d.jpg"] == nil)
        #expect(m.registerFrame("d.jpg", new, serial: 21, revision: fourth) && m.frames["d.jpg"] == new)
        // A view that leaves before it ever registered never registers afterwards; nor does its
        // leaving disturb the frame a newer view holds.
        #expect(!m.releaseFrame("d.jpg", serial: 19) && m.frames["d.jpg"] == new)
        #expect(!m.releaseFrame("e.jpg", serial: 30))
        #expect(!m.registerFrame("e.jpg", new, serial: 30, revision: fourth) && m.frames["e.jpg"] == nil)
    }

    /// A new layout drops the frames and keeps the claims: who owns each tile, the newest report
    /// taken, and the views that left still count, so nothing old comes back after it.
    @Test func framesGoAndClaimsStayAcrossALayout() {
        var tiles = TileFrames()
        let frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        let a = tiles.register("a", frame, serial: 2, revision: 1, current: 1)
        let b = tiles.register("b", frame, serial: 3, revision: 1, current: 1), left = tiles.release("b", serial: 3)
        #expect(a && b && left)
        tiles.forgetFrames()
        #expect(tiles.frames.isEmpty && tiles.owners == ["a": 2])
        // An older view of a, the view of b that left, and a report from the old layout: refused.
        let older = tiles.register("a", frame, serial: 1, revision: 1, current: 1)
        let gone = tiles.register("b", frame, serial: 3, revision: 2, current: 2)
        let stale = tiles.register("a", frame, serial: 2, revision: 1, current: 2)
        #expect(!older && !gone && !stale && tiles.frames.isEmpty)
        // The same view of a, in the new layout: taken.
        let anew = tiles.register("a", frame, serial: 2, revision: 2, current: 2)
        #expect(anew && tiles.frames["a"] == frame)
    }
}
