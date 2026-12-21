import LensKit
import SwiftUI

/// LensKit's floating masonry, laid out exactly. Every tile's shape is fixed by the index, so its
/// place is known before it is made: a seek lands on its first jump, a regroup knows where each
/// card will land, and only tiles near the screen are built. Columns hang at LensKit's depths,
/// drift against the pointer and scroll at slightly different speeds, as `Lens.SpatialGrid`
/// does.
struct Masonry {
    private static let gap: CGFloat = 22
    fileprivate static let depths = [0, 2, 1, 2, 0]

    struct Slot {
        let index: Int
        let column: Int
        let depth: Int
        /// Where the tile is drawn, in the grid's own space: the column's depth scale applied.
        let rect: CGRect
    }

    let slots: [Slot]
    private let indicesByColumn: [[Int]]
    let height: CGFloat
    let columns: Int

    /// Each column is in increasing y order, even when neighbouring columns have
    /// wildly different aspect ratios. A window lookup only walks the nearby rows.
    func indices(in column: Int, window: ClosedRange<CGFloat>?, drift: CGFloat) -> ArraySlice<Int> {
        guard let window, window.lowerBound <= height + drift, window.upperBound >= -drift else { return [] }
        let indices = indicesByColumn[column]
        var lo = 0, hi = indices.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if slots[indices[mid]].rect.maxY + drift < window.lowerBound { lo = mid + 1 }
            else { hi = mid }
        }
        let first = lo
        while lo < indices.count, slots[indices[lo]].rect.minY - drift <= window.upperBound { lo += 1 }
        return indices[first..<lo]
    }

    /// How far a column at `depth` moves against the pointer (-1 to 1 each way, from the middle).
    static func lift(depth: CGFloat, pointer: CGPoint) -> CGSize {
        CGSize(width: -pointer.x * (depth + 1) * 7, height: -pointer.y * (depth + 1) * 5)
    }

    /// How far a column at `depth` drifts as it scrolls, from where its top is in the scroll
    /// view: far columns scroll a little slower, at most `limit` a depth level.
    static func drift(depth: CGFloat, columnTop: CGFloat, limit: CGFloat) -> CGFloat {
        min(limit, max(-limit, -columnTop * 0.05)) * depth
    }

    init(aspects: [CGFloat], width: CGFloat, columns: Int) {
        let columns = max(1, columns)
        self.columns = columns
        let columnWidth = max(1, (width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns))
        var units = Array(repeating: CGFloat(0), count: columns)
        var bottoms = Array(repeating: CGFloat(0), count: columns)
        var slots = [Slot]()
        var indices = Array(repeating: [Int](), count: columns)
        var lowest: CGFloat = 0
        slots.reserveCapacity(aspects.count)
        for (index, aspect) in aspects.enumerated() {
            let aspect = max(0.001, aspect)
            // The shortest column takes the next tile, counted in heights per unit width.
            let column = units.indices.min { units[$0] < units[$1] } ?? 0
            units[column] += 1 / aspect
            let depth = Self.depths[column % Self.depths.count]
            let scale = 1 - CGFloat(depth) * 0.035
            let height = columnWidth / aspect
            // Each column sits lower by its depth and shrinks toward its top centre.
            let top = CGFloat(depth) * 42 + bottoms[column]
            let x = CGFloat(column) * (columnWidth + Self.gap) + columnWidth * (1 - scale) / 2
            slots.append(Slot(index: index, column: column, depth: depth,
                              rect: CGRect(x: x, y: top * scale, width: columnWidth * scale, height: height * scale)))
            indices[column].append(index)
            lowest = max(lowest, top * scale + height * scale)
            bottoms[column] += height + Self.gap
        }
        self.slots = slots
        indicesByColumn = indices
        // Where the lowest tile is drawn, its column's scale applied: nothing reserved below it.
        height = lowest
    }
}

struct MasonryGrid<Item: Identifiable, Tile: View>: View where Item.ID == String {
    let items: [Item]
    let layout: Masonry
    let width: CGFloat
    /// The vertical range worth building, in this grid's own space; nil builds nothing yet.
    let window: ClosedRange<CGFloat>?
    let visible: ClosedRange<CGFloat>?
    let pointer: CGPoint
    let driftLimit: CGFloat
    let reduceMotion: Bool
    @ViewBuilder let cell: (Item, Int, Bool) -> Tile

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<layout.columns, id: \.self) { column in
                let depth = Masonry.depths[column % Masonry.depths.count]
                let d = CGFloat(depth)
                let indices = layout.indices(in: column, window: window, drift: driftLimit)
                ZStack(alignment: .topLeading) {
                    ForEach(indices, id: \.self) { index in
                        let slot = layout.slots[index]
                        let onScreen = visible?.overlaps(slot.rect.minY...slot.rect.maxY) == true
                        cell(items[index], slot.depth, onScreen)
                            .frame(width: slot.rect.width, height: slot.rect.height)
                            .offset(x: slot.rect.minX, y: slot.rect.minY)
                            .id(items[slot.index].id)
                    }
                }
                .frame(width: width, height: layout.height, alignment: .topLeading)
                .offset(reduceMotion ? .zero : Masonry.lift(depth: d, pointer: pointer))
                .modifier(ScrollDrift(depth: d, limit: driftLimit, still: reduceMotion))
                .zIndex(Double(2 - depth))
            }
        }
        .frame(width: width, height: layout.height, alignment: .topLeading)
    }
}

/// Far columns scroll a little slower than near ones.
private struct ScrollDrift: ViewModifier {
    let depth: CGFloat
    let limit: CGFloat
    let still: Bool

    func body(content: Content) -> some View {
        let depth = depth, limit = limit, still = still
        content.visualEffect { content, proxy in
            content.offset(y: still ? 0 : Masonry.drift(depth: depth, columnTop: proxy.frame(in: .scrollView).minY, limit: limit))
        }
    }
}
