import SwiftUI

extension Lens {
    /// Masonry where each column floats at its own depth.
    public struct SpatialGrid<Item: Identifiable, Tile: View>: View {
        public init(tiles: [Item], columns: Int, pointer: CGPoint, driftLimit: CGFloat? = nil, reduceMotion: Bool = false, aspect: @escaping (Item) -> CGFloat, @ViewBuilder cell: @escaping (Item, Int) -> Tile) {
            self.tiles = tiles
            self.columns = max(1, columns)
            self.pointer = reduceMotion ? .zero : pointer
            self.driftLimit = driftLimit
            self.reduceMotion = reduceMotion
            self.aspect = aspect
            self.cell = cell
        }

        let tiles: [Item]
        let columns: Int
        let pointer: CGPoint
        let aspect: (Item) -> CGFloat
        let driftLimit: CGFloat?
        let reduceMotion: Bool
        let cell: (Item, Int) -> Tile

        private static var depths: [Int] { [0, 2, 1, 2, 0] }

        private var buckets: [[Item]] {
            var result = Array(repeating: [Item](), count: columns)
            var heights = Array(repeating: CGFloat(0), count: columns)
            for tile in tiles {
                let index = heights.indices.min { heights[$0] < heights[$1] } ?? 0
                result[index].append(tile)
                heights[index] += 1 / aspect(tile)
            }
            return result
        }

        public var body: some View {
            HStack(alignment: .top, spacing: 22) {
                ForEach(Array(buckets.enumerated()), id: \.offset) { column, items in
                    let depth = Self.depths[column % Self.depths.count]
                    let d = CGFloat(depth)
                    LazyVStack(spacing: 22) {
                        ForEach(items) { tile in
                            cell(tile, depth)
                        }
                    }
                    .padding(.top, d * 42)
                    .scaleEffect(1 - d * 0.035, anchor: .top)
                    .offset(x: -pointer.x * (d + 1) * 7, y: -pointer.y * (d + 1) * 5)
                    .visualEffect { content, proxy in
                        // Far columns scroll a little slower than near ones.
                        let delta = -proxy.frame(in: .scrollView).minY * 0.05
                        let drift = driftLimit.map { min($0, max(-$0, delta)) } ?? delta
                        return content.offset(y: reduceMotion ? 0 : drift * d)
                    }
                    .zIndex(Double(2 - depth))
                }
            }
        }
    }
}
