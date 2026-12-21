import CoreGraphics
import MediaIndex

/// What the gallery's layout, its seeks and its deal must agree on: where the grid sits in the
/// scroll view, how far its tiles move from their places, and where a tile is drawn. These are
/// the design's numbers, named once.
enum GalleryGeometry {
    /// Tiles and grids report their frames here, independent of scrolling.
    static let space = "gallery"
    /// The grid's inset from the scroll view's top, from each side, and the room below it.
    static let top: CGFloat = 66
    static let gutter: CGFloat = 48
    static let bottomInset: CGFloat = 132
    /// Drift per depth level, so a far column never reaches the next day's header.
    static let drift: CGFloat = 12
    /// Tiles are built a page at a time around the scroll offset.
    static let pageHeight: CGFloat = 400
    /// About the title row's height: the order switch pins once it has gone under it.
    static let titleRow: CGFloat = 54
    /// How far a group's header and ring reach from its grid's origin, which sits just below them.
    static let headerMargin: CGFloat = 120
    /// The width above which the grid has five columns rather than four.
    static let wide: CGFloat = 1320
    /// The most the pointer and the scroll can move a tile from its place, either way.
    static let reach: CGFloat = 3 * 7 + 2 * drift

    static func columns(for width: CGFloat) -> Int { width > wide ? 5 : 4 }

    /// The gallery's space to the scroll view's viewport.
    static func viewport(_ frame: CGRect, offset: CGFloat) -> CGRect {
        frame.offsetBy(dx: gutter, dy: top - offset)
    }

    /// The tiles worth building in a group whose grid starts at `originY`: what's on screen and
    /// a screenful either side, in the group's own space.
    static func buildRange(page: Int, originY: CGFloat, viewport: CGFloat) -> ClosedRange<CGFloat> {
        let top = CGFloat(page) * pageHeight - Self.top - originY
        return (top - viewport)...(top + pageHeight + viewport * 2)
    }

    /// Whether a group's header is within a screenful or two of the view, so its ring is worth a
    /// picture: from its grid's origin, which sits just below it.
    static func isNear(page: Int, originY: CGFloat, viewport: CGFloat) -> Bool {
        let top = CGFloat(page) * pageHeight - Self.top
        return originY + headerMargin >= top - viewport && originY - headerMargin <= top + pageHeight + viewport * 2
    }

    /// The very top, or the end (`goal`), and where a jump there goes first (`near`): a screen
    /// short of it from afar, to ease the rest of the way in; from within a screen, where the view
    /// is; under Reduce Motion, all the way.
    static func edgeApproach(top: Bool, offset: CGFloat, maxOffset: CGFloat, viewport: CGFloat,
                             still: Bool) -> (goal: CGFloat, near: CGFloat) {
        let goal = top ? 0 : maxOffset
        let near = still ? goal : top ? min(offset, viewport) : max(offset, maxOffset - viewport)
        return (goal, near)
    }

    /// Where to scroll so a tile shows, from where the view is: nowhere if it shows already,
    /// else just far enough, with a margin. A tile too tall for the view with its margins shows
    /// once it fills the view or its top is on screen, and otherwise comes in by its top, so a
    /// check made after landing agrees with the jump that landed.
    static func reveal(top: CGFloat, bottom: CGFloat, offset: CGFloat, viewport: CGFloat, margin: CGFloat = 24) -> CGFloat {
        let end = offset + viewport
        if bottom - top + margin * 2 > viewport {
            if top <= offset && bottom >= end { return offset }
            if top >= offset && top <= end - margin * 2 { return offset }
            return top - margin
        }
        if top >= offset, bottom <= end { return offset }
        return top < offset ? top - margin : bottom - viewport + margin
    }

    /// A tile's place in the gallery's space as drawn in the viewport at a scroll offset: moved
    /// as MasonryGrid draws its column, by the pointer and the scroll drift of its depth.
    static func drawn(_ rect: CGRect, depth: Int, originY: CGFloat, offset: CGFloat, pointer: CGPoint, still: Bool) -> CGRect {
        let frame = rect.offsetBy(dx: gutter, dy: top - offset)
        guard !still else { return frame }
        let d = CGFloat(depth)
        let lift = Masonry.lift(depth: d, pointer: pointer)
        // The column's top in the scroll view, as ScrollDrift reads it.
        let columnTop = originY + top - offset + lift.height
        let shift = Masonry.drift(depth: d, columnTop: columnTop, limit: drift)
        return frame.offsetBy(dx: lift.width, dy: lift.height + shift)
    }

    /// The tiles drawn on screen at an offset, from the exact layout, made or not: candidates
    /// within reach of the viewport, kept only if their drawn frame meets it.
    static func drawnTiles(_ groups: [(items: [MediaItem], origin: CGPoint, masonry: Masonry)], offset: CGFloat,
                           screen: CGSize, pointer: CGPoint, still: Bool) -> [(id: String, frame: CGRect)] {
        let top = offset - Self.top - reach, bottom = offset - Self.top + screen.height + reach
        let viewport = CGRect(origin: .zero, size: screen)
        var tiles = [(id: String, frame: CGRect)]()
        for group in groups where group.origin.y <= bottom && group.origin.y + group.masonry.height >= top {
            for slot in group.masonry.slots where group.items.indices.contains(slot.index) {
                let place = slot.rect.offsetBy(dx: group.origin.x, dy: group.origin.y)
                guard place.maxY >= top, place.minY <= bottom else { continue }
                let frame = drawn(place, depth: slot.depth, originY: group.origin.y, offset: offset, pointer: pointer, still: still)
                if frame.intersects(viewport) { tiles.append((group.items[slot.index].id, frame)) }
            }
        }
        return tiles
    }
}
