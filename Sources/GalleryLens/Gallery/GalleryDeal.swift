import CoreGraphics
import LensKit
import MediaIndex
import SwiftUI

/// The deal: a change of order shown as the gallery's cards taking off from where they were and
/// flying to their new places, the anchor kept where it was on screen. It owns what it takes
/// from the screen before the change (the snapshot) and the anchor of the deal under way; its
/// cards and headers are the model's `RegroupState`, which the overlay draws.
@MainActor final class GalleryDeal {
    /// What was on screen before a change of order, as shown (in the viewport), with the tile
    /// the deal is anchored on and where it sat on screen.
    struct Snapshot {
        /// What was showing, each with its picture: tiles, and mid-deal the cards in flight (one
        /// that lands before the next deal starts still has its frame here).
        let tiles: [(id: String, frame: CGRect, image: CGImage?)]
        let headers: [RegroupState.Header]
        let anchor: (id: String, screenY: CGFloat)?
        let offset: CGFloat
        /// The deal generation it was taken in: a cancel since (the user scrolling, new content,
        /// another section) makes it stale.
        let generation: Int
        /// Each snapshot its own: work waiting on one (a resize's retake) never touches another
        /// that has replaced it since.
        let identity = UUID()
    }

    /// At most this many cards fly; the farthest simply fade back in.
    static let maxCards = 80

    /// Its scroller owns it; a deal whose gallery has gone ends.
    private weak var scroller: GalleryScroller?
    private let model: ViewerModel
    /// The gallery just before a change of order.
    private(set) var snapshot: Snapshot?
    /// The deal under way's anchor, and where on screen it is kept.
    private var anchor: (id: String, screenY: CGFloat)?

    init(scroller: GalleryScroller, model: ViewerModel) {
        self.scroller = scroller
        self.model = model
    }

    // MARK: Pure parts

    /// A card's delay, from how far it is from the anchor: the nearest go first.
    nonisolated static func stagger(distance: CGFloat) -> Double { min(Double(distance) / 90 * 0.012, 0.24) }

    /// How far a card turns in flight, toward where it goes: `dx` points sideways.
    nonisolated static func turn(dx: CGFloat) -> Double { max(-1, min(1, Double(dx) / 300)) * 4 }

    /// The tile a deal keeps in place: the selection when it shows, else the one nearest `middle`.
    nonisolated static func anchor(among tiles: [(id: String, frame: CGRect)], selected: String?,
                                   middle: CGPoint) -> (id: String, frame: CGRect)? {
        tiles.first { $0.id == selected }
            ?? tiles.min { hypot($0.frame.midX - middle.x, $0.frame.midY - middle.y) < hypot($1.frame.midX - middle.x, $1.frame.midY - middle.y) }
    }

    /// The cards nearest `origin` first, at most `limit` of them.
    static func nearestFirst(_ cards: [RegroupState.Card], from origin: CGPoint, limit: Int) -> [RegroupState.Card] {
        let sorted = cards.sorted { hypot($0.center.x - origin.x, $0.center.y - origin.y) < hypot($1.center.x - origin.x, $1.center.y - origin.y) }
        return Array(sorted.prefix(limit))
    }

    // MARK: Before the change

    /// Notes what's on screen just before the order changes: the tiles (cards already flying
    /// carry on from where they are), the headers, and the anchor: the selection when it shows,
    /// else the tile nearest the middle. With no tile on screen there's no anchor.
    func capture() {
        guard let scroller else { return }
        let generation = model.regroup.generation
        // An order already committed but not yet drawn (two changes in one turn, the first sorted
        // at once): the screen still shows the layout the snapshot in hand was taken from, while
        // the model's groups are the undrawn order's. That snapshot stands, for the last order to
        // deal from.
        if model.sortRevision != model.regroup.handledRevision, let taken = snapshot, taken.generation == generation {
            return
        }
        let shownTiles = scroller.drawnTiles(offset: scroller.offset)
        // Mid-deal, what shows is the cards and the tiles already landed: the cards carry on,
        // landed tiles take off again, and the deal's anchor stays the anchor.
        let state = model.regroup
        if state.active {
            let flying = state.cards.map { (id: $0.id, frame: CGRect(x: $0.center.x - $0.size.width / 2, y: $0.center.y - $0.size.height / 2,
                                                                          width: $0.size.width, height: $0.size.height), image: $0.image) }
            let ids = Set(flying.map(\.id))
            let landed = shownTiles.filter { state.landed.contains($0.id) && !ids.contains($0.id) }
                .map { (id: $0.id, frame: $0.frame, image: state.images[$0.id]) }
            snapshot = Snapshot(tiles: landed + flying, headers: [], anchor: anchor, offset: scroller.offset, generation: generation)
            return
        }
        let middle = CGPoint(x: scroller.width / 2, y: scroller.viewport / 2)
        let anchor = Self.anchor(among: shownTiles, selected: model.selectedID, middle: middle)
        let visible = CGRect(x: -1e6, y: scroller.offset - GalleryGeometry.top, width: 2e6, height: scroller.viewport)
        let headers = model.sections.compactMap { section -> RegroupState.Header? in
            guard let frame = scroller.headerFrames[section.id], frame.intersects(visible) else { return nil }
            return RegroupState.Header(id: section.id, title: section.title, subtitle: section.subtitle,
                                       frame: GalleryGeometry.viewport(frame, offset: scroller.offset))
        }
        snapshot = Snapshot(tiles: shownTiles.map { (id: $0.id, frame: $0.frame, image: state.images[$0.id]) }, headers: headers,
                            anchor: anchor.map { ($0.id, $0.frame.minY) }, offset: scroller.offset, generation: generation)
    }

    /// What's on screen taken again after a resize, while the change of order it was taken for is
    /// still being sorted: the reflowed tiles and headers, and the anchor it had (none stays
    /// none), at its place on screen now if it shows, else where it was.
    private func recapture(anchor: (id: String, screenY: CGFloat)?) {
        capture()
        guard let taken = snapshot else { return }
        let kept = anchor.map { a in (id: a.id, screenY: taken.tiles.first { $0.id == a.id }?.frame.minY ?? a.screenY) }
        snapshot = Snapshot(tiles: taken.tiles, headers: taken.headers, anchor: kept, offset: taken.offset,
                            generation: taken.generation)
    }

    /// A resize reflows the columns under a deal: its cards were bound for the old layout, so it
    /// ends, and its own anchor is kept in view. With none (nothing was on screen) the offset
    /// stays, clamped by the new content.
    func resized() {
        let state = model.regroup
        let pending = snapshot.flatMap { $0.generation == state.generation ? $0 : nil }
        guard state.active || pending != nil else { return }
        let anchor = self.anchor?.id
        state.cancel()
        self.anchor = nil
        guard let pending else {
            if let anchor { scroller?.show(tile: anchor) }
            return
        }
        // A change of order not dealt yet (a big sort may still be running) is still dealt
        // when it lands, its anchor kept against the new order's layout; until the
        // reflowed gallery is taken again, without cards, whose places are stale. A newer
        // seek, publication, section or scroll voids it as before (by generation).
        let stripped = Snapshot(tiles: [], headers: [], anchor: pending.anchor, offset: pending.offset,
                                generation: state.generation)
        snapshot = stripped
        let revision = model.sortRevision
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            // The old order still showing, and the snapshot still this very one: not one
            // taken since for a newer change of order or by a later resize, nor voided.
            guard let self, model.arranging, model.sortRevision == revision, let kept = snapshot,
                  kept.identity == stripped.identity, kept.generation == state.generation else { return }
            recapture(anchor: pending.anchor)
        }
    }

    /// The deal under way is over: its anchor goes with it.
    func ended() { anchor = nil }

    // MARK: The deal

    /// Deals the gallery into its new order: cards take off from the tiles as they were, the
    /// anchor keeps its place on screen, then each card flies to its tile's new place, staggered
    /// outward from the anchor, and the tile takes over as it lands.
    func run(palettes: PaletteStore?) {
        guard let scroller, let first = snapshot else { return }
        snapshot = nil
        let state = model.regroup
        // Taken before a cancel: the gallery it shows is gone.
        guard first.generation == state.generation else { return }
        let underway = state.active
        state.generation &+= 1
        let generation = state.generation
        anchor = first.anchor
        // Anything asked of the scroll before no longer stands.
        scroller.voidRequests()
        // Only a deal under way has cards to carry on (from where they are); others may be
        // fading out of a finished one. A card that landed since the snapshot comes back from it.
        var cards = underway ? state.cards : []
        for tile in first.tiles where !cards.contains(where: { $0.id == tile.id }) {
            let frame = tile.frame
            cards.append(RegroupState.Card(id: tile.id, image: tile.image ?? state.images[tile.id], tone: tone(tile.id, palettes),
                                           center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size))
        }
        // Nearest the anchor first; at most 80 fly, the farthest simply fade back in.
        let origin = first.anchor.flatMap { a in cards.first { $0.id == a.id }?.center } ?? CGPoint(x: scroller.width / 2, y: scroller.viewport / 2)
        cards = Self.nearestFirst(cards, from: origin, limit: Self.maxCards)
        withTransaction(\.disablesAnimations, true) {
            state.cards = cards
            // Old headers already sinking keep sinking; a fresh deal starts with nothing leaving.
            if !underway {
                state.headers = first.headers
                state.leaving = []
                state.returning = []
            }
            state.landed = []
            state.landedHeaders = []
            state.active = true
        }
        // Old headers are drawn as they were first, then sink.
        if !scroller.still, !underway {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(17))
                guard state.generation == generation else { return }
                withAnimation(.easeIn(duration: 0.35)) {
                    for i in state.headers.indices { state.headers[i].gone = true }
                }
            }
        }
        Task { @MainActor [weak self] in
            // The new layout, then the anchor back where it was on screen (clamped); with no
            // anchor the view stays where it is, so reversing from the top stays on the hero.
            // Wait for the new layout: the anchor's place, read again each frame, has held
            // for two frames in a row (at most a dozen frames).
            var place: CGRect?
            var steady = 0
            for _ in 0..<12 where steady < 2 {
                try? await Task.sleep(for: .milliseconds(17))
                guard state.generation == generation else { return }
                // A gallery gone mid-deal: the deal ends with it.
                guard let scroller = self?.scroller else { state.cancel(); return }
                let now = first.anchor.flatMap { scroller.rect(of: $0.id) }
                steady = now != nil && now == place ? steady + 1 : 0
                place = now
                if first.anchor == nil, steady == 0 { steady = 2 }
            }
            // Nothing held across the wait below: the scroller is read for the solve alone.
            do {
                guard let scroller = self?.scroller else { state.cancel(); return }
                Self.keepAnchor(first, at: place, in: scroller)
            }
            try? await Task.sleep(for: .milliseconds(34))
            guard state.generation == generation else { return }
            guard let self, let scroller = self.scroller else { state.cancel(); return }
            scroller.still ? fade(state, generation) : fly(state, generation, first: first, scroller: scroller, palettes: palettes)
        }
    }

    /// The view moved so the anchor, now at `place` in the new layout, is drawn where it was on
    /// screen: its column's drift included, which moves with the scroll, so solved three times
    /// over; clamped to the content. With no anchor the view stays where it is.
    private static func keepAnchor(_ first: Snapshot, at place: CGRect?, in scroller: GalleryScroller) {
        var target = first.offset
        if let anchor = first.anchor, let place {
            target = place.minY + GalleryGeometry.top - anchor.screenY
            for _ in 0..<3 {
                guard let drawn = scroller.shown(anchor.id, offset: target) else { break }
                target += drawn.minY - anchor.screenY
            }
        }
        let clamped = min(max(0, target), scroller.maxOffset)
        if abs(clamped - scroller.offset) > 0.5 {
            scroller.snap(to: clamped)
        }
    }

    /// Reduce Motion: the old picture fades out as the new one fades in, the anchor kept.
    private func fade(_ state: RegroupState, _ generation: Int) {
        withAnimation(.easeInOut(duration: 0.3)) {
            for i in state.cards.indices { state.cards[i].opacity = 0 }
            for i in state.headers.indices { state.headers[i].gone = true }
            state.active = false
        }
        anchor = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(340))
            guard state.generation == generation else { return }
            state.cards = []
            state.headers = []
        }
    }

    /// What a flight is reckoned from: the screen, the tiles on it once the new order is drawn,
    /// and the delay of a card by where it is.
    private struct Flight {
        let offset: CGFloat
        let screen: CGRect
        let after: [(id: String, frame: CGRect)]
        let anchorCenter: CGPoint
        func rank(_ point: CGPoint) -> Double { GalleryDeal.stagger(distance: hypot(point.x - anchorCenter.x, point.y - anchorCenter.y)) }
    }

    /// The flight itself, as a list of timed events run in order: the cards, the newcomers, the
    /// headers, then the end. Where two times are equal, the order they were added in holds.
    private func fly(_ state: RegroupState, _ generation: Int, first: Snapshot, scroller: GalleryScroller, palettes: PaletteStore?) {
        state.flown = generation
        let offset = scroller.offset
        let screen = CGRect(x: 0, y: 0, width: scroller.width, height: scroller.viewport)
        let after = scroller.drawnTiles(offset: offset)
        let anchorCenter = first.anchor.flatMap { scroller.shown($0.id, offset: offset) }
            .map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: screen.midX, y: screen.midY)
        let flight = Flight(offset: offset, screen: screen, after: after, anchorCenter: anchorCenter)
        var events = [(time: Double, run: () -> Void)]()
        let carded = flyCards(state, flight, scroller: scroller, events: &events)
        arriveNewcomers(state, generation, flight, carded: carded, scroller: scroller, palettes: palettes, events: &events)
        landHeaders(state, flight, scroller: scroller, events: &events)
        finish(state, events: &events)
        events.sort { $0.time < $1.time }
        Task { @MainActor in
            let start = ContinuousClock.now
            for event in events {
                try? await Task.sleep(until: start + .milliseconds(Int(event.time * 1000)))
                guard state.generation == generation else { return }
                event.run()
            }
        }
    }

    /// Each card flies to its new place, lifting and turning a little toward where it goes; one
    /// whose new place is off screen (or gone) heads for that edge and fades out there. Returns
    /// the cards' ids.
    private func flyCards(_ state: RegroupState, _ flight: Flight, scroller: GalleryScroller,
                          events: inout [(time: Double, run: () -> Void)]) -> Set<String> {
        let spring = Animation.spring(response: 0.55, dampingFraction: 0.82)
        let screen = flight.screen
        var carded = Set<String>()
        for index in state.cards.indices {
            let card = state.cards[index]
            carded.insert(card.id)
            let destination = scroller.shown(card.id, offset: flight.offset)
            if let destination, destination.intersects(screen) {
                let delay = flight.rank(CGPoint(x: destination.midX, y: destination.midY))
                let turn = Self.turn(dx: destination.midX - card.center.x)
                // One that was leaving and is brought back by a quick change returns whole.
                if state.leaving.remove(card.id) != nil { state.returning.insert(card.id) }
                withAnimation(spring.delay(delay)) {
                    state.cards[index].center = CGPoint(x: destination.midX, y: destination.midY)
                    state.cards[index].size = destination.size
                    state.cards[index].opacity = 1
                    state.cards[index].blur = 0
                }
                withAnimation(.easeOut(duration: 0.22).delay(delay)) {
                    state.cards[index].scale = 1.04
                    state.cards[index].rotation = turn
                }
                events.append((delay + 0.24, {
                    guard let i = state.cards.firstIndex(where: { $0.id == card.id }) else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        state.cards[i].scale = 1
                        state.cards[i].rotation = 0
                    }
                }))
                events.append((delay + 0.62, { Self.land(state, card.id) }))
            } else {
                let below = destination.map { $0.midY > screen.midY } ?? true
                let y = destination == nil ? card.center.y : below ? screen.maxY + card.size.height / 2 : screen.minY - card.size.height / 2
                let delay = flight.rank(card.center)
                state.leaving.insert(card.id)
                withAnimation(spring.delay(delay)) {
                    state.cards[index].center = CGPoint(x: destination?.midX ?? card.center.x, y: y)
                    state.cards[index].opacity = 0
                }
                events.append((delay + 0.6, { state.cards.removeAll { $0.id == card.id } }))
            }
        }
        return carded
    }

    /// Tiles newly on screen arrive in depth, as LensKit's arrivals do: drawn in depth first, then
    /// brought forward. Past the card limit, they simply fade in.
    private func arriveNewcomers(_ state: RegroupState, _ generation: Int, _ flight: Flight, carded: Set<String>,
                                 scroller: GalleryScroller, palettes: PaletteStore?,
                                 events: inout [(time: Double, run: () -> Void)]) {
        let room = max(0, Self.maxCards - state.cards.count)
        let newcomers = flight.after.filter { !carded.contains($0.id) }
        var arrivals = [(id: String, delay: Double)]()
        for (n, tile) in newcomers.enumerated() {
            guard let frame = scroller.shown(tile.id, offset: flight.offset) else { continue }
            let delay = flight.rank(CGPoint(x: frame.midX, y: frame.midY))
            guard n < room else {
                events.append((delay + 0.3, { withAnimation(.easeOut(duration: 0.3)) { _ = state.landed.insert(tile.id) } }))
                continue
            }
            var card = RegroupState.Card(id: tile.id, image: state.images[tile.id], tone: tone(tile.id, palettes),
                                         center: CGPoint(x: frame.midX, y: frame.midY), size: frame.size)
            (card.scale, card.opacity, card.blur) = (0.9, 0, 14)
            state.cards.append(card)
            arrivals.append((tile.id, delay))
            events.append((delay + 0.55, { Self.land(state, tile.id) }))
        }
        guard !arrivals.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(17))
            guard state.generation == generation else { return }
            for arrival in arrivals {
                guard let i = state.cards.firstIndex(where: { $0.id == arrival.id }) else { continue }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85).delay(max(0, arrival.delay - 0.017))) {
                    state.cards[i].scale = 1
                    state.cards[i].opacity = 1
                    state.cards[i].blur = 0
                }
            }
        }
    }

    /// Headers arrive from behind with their group's first row on screen.
    private func landHeaders(_ state: RegroupState, _ flight: Flight, scroller: GalleryScroller,
                             events: inout [(time: Double, run: () -> Void)]) {
        for section in model.sections {
            guard let frame = scroller.headerFrames[section.id].map({ GalleryGeometry.viewport($0, offset: flight.offset) }),
                  frame.intersects(flight.screen) else { continue }
            let firstRow = flight.after.first { tile in section.items.first?.id == tile.id }?.frame
            let delay = flight.rank(CGPoint(x: frame.midX, y: firstRow?.midY ?? frame.maxY))
            events.append((delay, {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { _ = state.landedHeaders.insert(section.id) }
            }))
        }
    }

    /// A tenth of a second after the last event, the deal is over: its cards, headers and anchor go.
    private func finish(_ state: RegroupState, events: inout [(time: Double, run: () -> Void)]) {
        let end = (events.map(\.time).max() ?? 0) + 0.1
        events.append((end, { [weak self] in
            withTransaction(\.disablesAnimations, true) {
                state.active = false
                state.cards = []
                state.headers = []
                state.landed = []
                state.landedHeaders = []
            }
            state.leaving = []
            state.returning = []
            self?.anchor = nil
        }))
    }

    /// A card lands: its tile takes over in the same frame, at once.
    private static func land(_ state: RegroupState, _ id: String) {
        withTransaction(\.disablesAnimations, true) {
            state.landed.insert(id)
            state.cards.removeAll { $0.id == id }
        }
    }

    private func tone(_ id: String, _ palettes: PaletteStore?) -> Palette {
        model.item(id).flatMap { palettes?[$0] } ?? Palette.placeholder(for: id)
    }
}
