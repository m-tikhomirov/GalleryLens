import LensKit
import MediaIndex
import SwiftUI

/// The deal when the order changes: the photographs fly from where they were to where they now
/// are, instead of the grid cutting to a new one. While it runs the real tiles and headers stay
/// hidden; each comes back the moment its card lands on it.
@MainActor @Observable final class RegroupState {
    struct Card: Identifiable {
        let id: String
        var image: CGImage?
        var tone: Palette
        var center: CGPoint
        var size: CGSize
        var scale: CGFloat = 1
        var rotation: Double = 0
        var opacity: Double = 1
        var blur: CGFloat = 0
    }

    /// A header as it was, sinking away.
    struct Header: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let frame: CGRect
        var gone = false
    }

    var cards: [Card] = []
    var headers: [Header] = []
    /// A deal is on: tiles and headers show only once landed.
    var active = false
    var landed = Set<String>()
    var landedHeaders = Set<String>()
    /// Each change of order takes a number; anything from an older one is dropped, a snapshot
    /// taken before a cancel included.
    @ObservationIgnored var generation = 0
    /// The order revision the gallery has last dealt (or found nothing to deal for), and the
    /// generation whose cards last had their destinations assigned.
    @ObservationIgnored var handledRevision = 0
    @ObservationIgnored var flown = 0
    /// The newest publication the latest snapshot knew of.
    @ObservationIgnored var publication = 0
    /// Cards sent off screen, and those a later change brought back on: for the harness.
    @ObservationIgnored var leaving = Set<String>()
    @ObservationIgnored var returning = Set<String>()
    /// The pictures tiles are showing, so a card can carry one.
    @ObservationIgnored var images = [String: CGImage]()

    func hides(_ id: String) -> Bool { active && !landed.contains(id) }

    /// Ends a deal at once: a newer layout (new content, another section) or the user's own
    /// scrolling has made it obsolete. Its remaining steps are dropped by number.
    func cancel() {
        generation &+= 1
        guard active || !cards.isEmpty || !headers.isEmpty else { return }
        withTransaction(\.disablesAnimations, true) {
            active = false
            cards = []
            headers = []
            landed = []
            landedHeaders = []
        }
        leaving = []
        returning = []
    }

    func hidesHeader(_ id: String) -> Bool { active && !landedHeaders.contains(id) }
}

/// The cards in flight and the old headers sinking, drawn over the gallery in its viewport.
struct RegroupOverlay: View {
    let state: RegroupState
    /// Reduce Motion: old headers only fade.
    var still = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(state.headers) { header in
                VStack(alignment: .leading, spacing: 3) {
                    Text(header.title)
                        .font(.display(30, weight: .bold))
                        .tracking(-0.9)
                    Text(header.subtitle)
                        .font(.rounded(12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 60)
                .frame(width: header.frame.width, height: header.frame.height, alignment: .leading)
                .scaleEffect(header.gone && !still ? 0.94 : 1, anchor: .leading)
                .blur(radius: header.gone && !still ? 10 : 0)
                .opacity(header.gone ? 0 : 1)
                .position(x: header.frame.midX, y: header.frame.midY)
            }
            ForEach(state.cards) { card in
                let lift = max(0, card.scale - 1) / 0.04
                ZStack {
                    Lens.MeshArt(palette: card.tone)
                    if let image = card.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .frame(width: card.size.width, height: card.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.16 + 0.12 * lift), radius: 12 + 14 * lift, y: 6 + 8 * lift)
                .scaleEffect(card.scale)
                .rotationEffect(.degrees(card.rotation))
                .blur(radius: card.blur)
                .opacity(card.opacity)
                .position(card.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
