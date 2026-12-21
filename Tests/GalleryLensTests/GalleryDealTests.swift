import CoreGraphics
import Foundation
import LensKit
import MediaIndex
import Testing
@testable import GalleryLens

@Suite struct GalleryDealTests {
    @MainActor private func card(_ id: String, at center: CGPoint) -> RegroupState.Card {
        RegroupState.Card(id: id, image: nil, tone: Palette.placeholder(for: id), center: center, size: CGSize(width: 100, height: 80))
    }

    /// Cards leave in order of distance from the anchor, 12 ms each 90 points out, the farthest
    /// at most a quarter of a second late; the nearest are the ones that fly.
    @MainActor @Test func cardsNearTheAnchorGoFirst() {
        #expect(GalleryDeal.stagger(distance: 0) == 0)
        #expect(abs(GalleryDeal.stagger(distance: 900) - 0.12) < 1e-9)
        #expect(GalleryDeal.stagger(distance: 10_000) == 0.24)
        let cards = [card("far", at: CGPoint(x: 900, y: 0)), card("near", at: CGPoint(x: 10, y: 0)), card("mid", at: CGPoint(x: 0, y: 300))]
        #expect(GalleryDeal.nearestFirst(cards, from: .zero, limit: 80).map(\.id) == ["near", "mid", "far"])
    }

    /// A card turns a little toward where it goes, up to 4 degrees either way.
    @Test func aCardTurnsTowardWhereItGoes() {
        #expect(GalleryDeal.turn(dx: 0) == 0)
        #expect(GalleryDeal.turn(dx: 150) == 2 && GalleryDeal.turn(dx: -150) == -2)
        #expect(GalleryDeal.turn(dx: 5_000) == 4 && GalleryDeal.turn(dx: -5_000) == -4)
    }

    /// The deal keeps the selection in place when it shows; otherwise the tile nearest the middle;
    /// with nothing on screen, nothing.
    @Test func theAnchorIsTheSelectionElseTheMiddle() {
        let tiles: [(id: String, frame: CGRect)] = [("a", CGRect(x: 0, y: 0, width: 100, height: 100)),
                                                    ("b", CGRect(x: 450, y: 250, width: 100, height: 100)),
                                                    ("c", CGRect(x: 900, y: 500, width: 100, height: 100))]
        let middle = CGPoint(x: 500, y: 300)
        #expect(GalleryDeal.anchor(among: tiles, selected: "c", middle: middle)?.id == "c")
        #expect(GalleryDeal.anchor(among: tiles, selected: "gone", middle: middle)?.id == "b")
        #expect(GalleryDeal.anchor(among: tiles, selected: nil, middle: middle)?.id == "b")
        #expect(GalleryDeal.anchor(among: [], selected: "a", middle: middle) == nil)
    }

    /// At most eighty cards fly, the nearest; the rest fade back in.
    @MainActor @Test func atMostEightyCardsFly() {
        let cards = (0..<200).map { card("c\($0)", at: CGPoint(x: CGFloat($0) * 10, y: 0)) }
        let flying = GalleryDeal.nearestFirst(cards.reversed(), from: .zero, limit: GalleryDeal.maxCards)
        #expect(GalleryDeal.maxCards == 80 && flying.count == 80)
        #expect(flying.first?.id == "c0" && flying.last?.id == "c79")
    }
}
