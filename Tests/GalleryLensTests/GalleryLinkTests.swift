import AppKit
import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct GalleryLinkTests {
    /// Every arrow key's scroll reaches the gallery as it's asked, the same tile again included (the
    /// last one, pressed again after scrolling away); a selection alone scrolls nothing.
    @MainActor @Test func everyScrollIsHandedOver() {
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        model.replace([mock("a", .still), mock("b", .still), mock("c", .still)])
        let gallery = FakeGallery()
        model.gallery = gallery
        model.move(1)
        model.move(1)
        model.move(1)
        model.select(model.filtered[0])
        // No tile has reported its frame: up goes a row of columns back, and stops at the first.
        model.vertical(-1)
        #expect(gallery.revealed == ["b", "c", "c", "a"] && model.selectedID == "a")
    }

    /// Two galleries on one model, the newer appearing before the older has gone, each scrolling
    /// with the middle button: the older leaving stops its own scrolling and takes nothing from
    /// the newer, neither the link, the jump buttons nor the mark; the newer one's own loss then
    /// clears its mark, and its leaving the link.
    @MainActor @Test func aGalleryThatLeftLaterLeavesTheNewOneAttached() {
        let model = sectionModel([sectionItem("a.jpg", .still)])
        let older = GalleryScroller(model: model), newer = GalleryScroller(model: model)
        older.auto.showsCursor = false
        newer.auto.showsCursor = false
        older.attach()
        older.beginAutoscroll(in: NSScrollView(), from: .zero, when: 0, at: CGPoint(x: 10, y: 10))
        newer.attach()
        newer.beginAutoscroll(in: NSScrollView(), from: .zero, when: 0, at: CGPoint(x: 20, y: 20))
        model.canJumpUp = true
        model.canJumpDown = true
        #expect(older.auto.active && newer.auto.active && model.gallery === newer)
        older.detach()
        #expect(!older.auto.active && newer.auto.active)
        #expect(model.gallery === newer && model.canJumpUp && model.canJumpDown && model.autoscrollAnchor == CGPoint(x: 20, y: 20))
        newer.auto.lost?()
        #expect(!newer.auto.active && model.autoscrollAnchor == nil)
        newer.detach()
        #expect(model.gallery == nil && !model.canJumpUp && !model.canJumpDown)
    }
}
