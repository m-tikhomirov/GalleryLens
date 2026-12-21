import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct HoverTests {
    @MainActor @Test func scrollCancelsPendingAndPlayingPreviewsAndRechecksTheSameTile() async throws {
        let model = ViewerModel(preferences: Preferences(ephemeral: true), preview: Preview())
        defer { model.stop() }
        let gallery = FakeGallery()
        model.gallery = gallery
        let video = mock("hover.mov", .video)
        model.replace([video])
        gallery.under = (video.id, false)
        model.hover(video, inside: true)
        #expect(model.preview.item == video)
        model.scrolled()
        #expect(model.scrolling && model.preview.item == nil && model.preview.player == nil)
        // Another request for the same tile must wait until scrolling stops.
        model.preview.start(video, owner: model)
        #expect(model.preview.item == nil && model.preview.player == nil)
        try await eventually { model.preview.current(video, owner: model) != nil }
        #expect(model.preview.current(video, owner: model) != nil)
        model.scrolled()
        #expect(model.preview.player == nil)
        gallery.under = nil
        try await eventually { !model.scrolling }
        #expect(model.hoveredID == nil && model.preview.item == nil)
    }

    /// A hover moving from one tile to the next tells the readers of those two tiles only.
    @MainActor @Test func hoverTellsOnlyItsTiles() {
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        model.replace([mock("a", .still), mock("b", .still), mock("c", .still)])
        model.hoveredID = "a"
        let a = Flag(), b = Flag(), c = Flag()
        for (id, flag) in [("a", a), ("b", b), ("c", c)] {
            withObservationTracking { _ = model.isHovered(id) } onChange: { flag.raised = true }
        }
        model.hoveredID = "b"
        #expect(a.raised && b.raised && !c.raised)
        #expect(!model.isHovered("a") && model.isHovered("b") && !model.isHovered("c"))
    }

    /// Mid-scroll, tiles passing under the pointer change nothing; once the gallery has been still a
    /// moment, the hover goes to the tile under the pointer.
    @MainActor @Test func hoverHoldsWhileTheGalleryScrolls() async throws {
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        let gallery = FakeGallery()
        model.gallery = gallery
        model.replace([mock("a", .still), mock("b", .still), mock("c", .still)])
        func item(_ id: String) -> MediaItem { model.filtered.first { $0.id == id }! }
        model.hover(item("a"), inside: true)
        gallery.under = ("c", false)
        model.scrolled()
        model.hover(item("b"), inside: true)
        model.hover(item("a"), inside: false)
        #expect(model.hoveredID == "a" && model.scrolling)
        try await eventually { !model.scrolling }
        #expect(model.hoveredID == "c" && !model.scrolling)
    }

    /// Once the gallery is still with the pointer on the folder's cover, the cover's item lights
    /// the backdrop again; it never starts a preview, even for a video.
    @MainActor @Test func theCoverIsHoveredAgainWhenScrollingStopsOnIt() async throws {
        let model = ViewerModel(preferences: Preferences(ephemeral: true), preview: Preview())
        let gallery = FakeGallery()
        model.gallery = gallery
        model.replace([mock("a", .video), mock("b", .still)])
        func item(_ id: String) -> MediaItem { model.filtered.first { $0.id == id }! }
        gallery.under = ("a", true)
        model.scrolled()
        try await eventually { !model.scrolling }
        #expect(model.hoveredID == "a" && model.preview.current(item("a"), owner: model) == nil)
    }

    /// A video's cover and its own tile are the same item, told apart by kind: resting from the
    /// previewing tile onto the cover stops the preview and lets the tile down, the backdrop
    /// still lit for the item; resting back on the tile lifts it and previews again.
    @MainActor @Test func aCoverAndItsOwnTileAreToldApart() async throws {
        // Thumbnails of its own that always come: the shared cache, on disk, may know this clip
        // (which isn't there) as unreadable from another test or run, and an unreadable item
        // never previews.
        let picture = try swatch()
        let model = ViewerModel(preferences: Preferences(ephemeral: true), thumbnails: Thumbnails(decoder: { _, _ in picture }),
                                preview: Preview())
        let gallery = FakeGallery()
        model.gallery = gallery
        model.replace([mock("cover-and-tile.mov", .video)])
        let a = try #require(model.filtered.first)
        model.hover(a, inside: true)
        // A preview starts a moment after the pointer arrives (later on a busy main actor).
        try await eventually { model.preview.current(a, owner: model) != nil }
        #expect(model.isHovered(a.id) && model.preview.current(a, owner: model) != nil)
        gallery.under = (a.id, true)
        model.scrolled()
        try await eventually { model.hoveringCover }
        #expect(model.hoveredID == a.id && model.hoveringCover && !model.isHovered(a.id) && model.preview.current(a, owner: model) == nil)
        gallery.under = (a.id, false)
        model.scrolled()
        try await eventually { !model.hoveringCover && model.preview.current(a, owner: model) != nil }
        #expect(model.hoveredID == a.id && !model.hoveringCover && model.isHovered(a.id) && model.preview.current(a, owner: model) != nil)
    }
}
