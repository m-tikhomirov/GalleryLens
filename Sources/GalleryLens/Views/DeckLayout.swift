import MediaIndex
import SwiftUI

/// Where everything sits. The front card fits between the close button and the dock; the fan
/// spreads from its edges. With Info on, card and panel are centred together.
struct DeckLayout {
    static let overlap: CGFloat = 44
    let canvas: CGSize
    /// The largest box the front item fits into, before zoom.
    let box: CGSize
    let centerY: CGFloat
    let panelWidth: CGFloat
    let info: Bool
    /// Full screen: the item fits the whole window, edge to edge on its long side.
    let full: Bool

    init(canvas: CGSize, info: Bool, playing: Bool, full: Bool = false) {
        self.canvas = canvas
        self.info = info && !full
        self.full = full
        panelWidth = canvas.width >= 1240 ? 420 : 360
        if full {
            box = canvas
            centerY = canvas.height / 2
            return
        }
        let top: CGFloat = playing ? 48 : 76
        let bottom: CGFloat = 112
        let height = max(200, canvas.height - top - bottom)
        var width = canvas.width * (playing ? 0.56 : 0.5)
        if info { width = min(canvas.width * 0.56, canvas.width - panelWidth - 200) }
        box = CGSize(width: max(240, width), height: height)
        centerY = top + height / 2
    }

    /// In full screen a document takes the whole screen: Quick Look fits its own pages, which
    /// can be any shape after the first; elsewhere it keeps its stable thumbnail shape.
    func frontSize(for item: MediaItem) -> CGSize {
        if full, item.kind == .document { return box }
        return fit(item, in: box, exact: full)
    }

    /// Neighbours stand as tall as the front card, but never wider than most of the box.
    func neighborSize(for item: MediaItem, front: CGSize) -> CGSize {
        fit(item, in: CGSize(width: box.width * 0.8, height: front.height))
    }

    /// The item's true shape, so even a very tall screenshot fits whole rather than cropped.
    /// Full screen keeps the exact fractional size: rounding up there would crop the ends.
    private func fit(_ item: MediaItem, in space: CGSize, exact: Bool = false) -> CGSize {
        let aspect = CGFloat(max(0.001, item.aspect))
        let h = min(space.height, space.width / aspect)
        return exact ? CGSize(width: h * aspect, height: h) : CGSize(width: (h * aspect).rounded(), height: h.rounded())
    }

    /// How far Info reaches over the front card. A photo's edge tucks under it; a document
    /// keeps clear, a little apart, since its live preview is interactive to its last point.
    /// A song's controls run to its card's edge, so it keeps clear like a document.
    private static func infoReach(over item: MediaItem?) -> CGFloat {
        item?.kind == .document || item?.kind == .audio ? -16 : overlap
    }

    func frontX(item: MediaItem?) -> CGFloat {
        info ? canvas.width / 2 - (panelWidth - Self.infoReach(over: item)) / 2 : canvas.width / 2
    }

    func panelX(front: CGSize, item: MediaItem?) -> CGFloat {
        frontX(item: item) + front.width / 2 - Self.infoReach(over: item) + panelWidth / 2
    }

    /// The tall pager's widest: its content is held to this, the number shrinking to fit.
    static let pagerColumn: CGFloat = 124
    /// The tall pager's column at the leading edge: its margin, the column and a gap.
    static let pagerGutter: CGFloat = 28 + pagerColumn + 16
    /// The top band the one-line pager sits in, clear of every card (whose box starts lower).
    static let pagerBand: ClosedRange<CGFloat> = 22...62

    /// Whether the tall pager fits beside the front card. When the gutter is too narrow (a
    /// small window with Info open), it becomes one line along the top instead, never over the
    /// card, whose live document stays readable to its edge. Full screen keeps it beside: its
    /// chrome fades away.
    func pagerBeside(front: CGSize, item: MediaItem?) -> Bool {
        full || frontX(item: item) - front.width / 2 >= Self.pagerGutter
    }

    /// Distance from the front card's centre. The first neighbour shows about two thirds of
    /// itself past the front card's edge; the second peeks out past the first.
    func x(for offset: Int, sizes: [Int: CGSize]) -> CGFloat {
        guard offset != 0, let front = sizes[0] else { return 0 }
        let side = CGFloat(offset.signum())
        let first = (sizes[offset.signum()]?.width ?? 0) * DeckFan.scale(1)
        let firstX = front.width / 2 + 26 + first * 0.12
        if abs(offset) == 1 { return side * firstX }
        let second = (sizes[offset]?.width ?? 0) * DeckFan.scale(2)
        return side * (firstX + first / 2 + 12 + second * 0.08)
    }
}

/// The fan of cards on both sides: they lean out from the bottom, shrink and soften with
/// distance. Washed into daylight in light mode, sunk into the dark in dark mode.
struct DeckFan: ViewModifier {
    let offset: Int
    let hovering: Bool
    let still: Bool
    let dark: Bool

    nonisolated static func scale(_ depth: Int) -> CGFloat { 1 - 0.12 * CGFloat(depth) }

    func body(content: Content) -> some View {
        let d = abs(offset)
        let lift = hovering && d > 0
        content
            .scaleEffect(Self.scale(d) + (lift ? 0.02 : 0), anchor: .bottom)
            .rotationEffect(.degrees(still ? 0 : Double(offset) * 3.5), anchor: .bottom)
            .saturation(d == 0 ? 1 : lift ? 0.95 : 0.8)
            .brightness(d == 0 ? 0 : dark ? (lift ? -0.04 : -0.08 * Double(d)) : (lift ? 0.02 : 0.04 * Double(d)))
            .blur(radius: still || d == 0 || lift ? 0 : 1.4 * CGFloat(d))
            .opacity(d == 0 ? 1 : lift ? 0.96 : 1 - 0.2 * Double(d))
    }
}
