import AppKit
import MediaIndex
import Observation
import SwiftUI

/// The gallery's scroll: SwiftUI's scroll position and what the visible tiles are built from,
/// observed; where the scroll view actually is, each group's layout, the seek queue and the
/// scroll drivers, a plain box, so scrolling doesn't re-render the grid; and what moves the view
/// (seeks, the wheel, middle-click scrolling, the jumps to either end), with the gallery's
/// reactions to its own geometry. The view builds one and lends it its closures.
@MainActor @Observable final class GalleryScroller: GalleryControls {
    /// Set by the scroller itself, and through the view's binding by SwiftUI.
    var position = ScrollPosition()
    /// Where each group's grid starts, once laid out: what the visible window and seeks need.
    private(set) var origins = [String: CGPoint]()
    /// The scroll position in coarse steps, so the window of built tiles moves without the
    /// gallery re-rendering on every scrolled point.
    private var page = 0
    private(set) var viewport: CGFloat = 900
    /// Where the pointer is over the gallery, from -1 to 1 each way: the columns drift against it.
    private(set) var pointer: CGPoint = .zero

    @ObservationIgnored private let model: ViewerModel
    /// Where the order switch ends, in the gallery's space: past the title row, it's pinned.
    @ObservationIgnored private var switchBottom: CGFloat = 0
    @ObservationIgnored private(set) var offset: CGFloat = 0
    @ObservationIgnored private(set) var maxOffset: CGFloat = 0
    @ObservationIgnored private var requested: CGFloat = -1
    /// While a glide runs, the window of built tiles also holds still: re-rendering it
    /// mid-flight cuts the animation short.
    let queue = SeekQueue()
    /// A mouse wheel's step still easing in.
    let wheel = WheelGlide()
    /// Middle-click scrolling.
    let auto = AutoScroll()
    @ObservationIgnored private(set) var width: CGFloat = 0
    @ObservationIgnored private(set) var headerFrames = [String: CGRect]()
    /// A change of order, dealt: what it took from the screen and the anchor it keeps.
    @ObservationIgnored private(set) lazy var deal = GalleryDeal(scroller: self, model: model)
    #if DEBUG
    /// Each group's grid as last measured, for the harness's account of a tile's place.
    @ObservationIgnored private(set) var gridFrames = [String: CGRect]()
    #endif
    /// Where the pointer went during a deal, applied when it ends.
    @ObservationIgnored private var deferredPointer: CGPoint?
    /// Reduce Motion, as the view last saw it: the scroller can't read the environment itself.
    @ObservationIgnored var still = false
    @ObservationIgnored private var layouts = [String: (key: LayoutKey, masonry: Masonry)]()

    private struct LayoutKey: Equatable {
        let width: CGFloat, columns: Int, revision: Int
    }

    struct Metrics: Equatable {
        let offset: CGFloat, maxOffset: CGFloat, height: CGFloat, width: CGFloat
    }

    /// Made on every GalleryView.init, all but the first dropped at once: nothing here but wiring.
    init(model: ViewerModel) {
        self.model = model
        wheel.rested = { [weak self] place in self?.hold(at: place) }
        auto.lost = { [weak self] in self?.endAutoscroll() }
    }

    // MARK: Attached to the model

    /// The gallery appears: orders committed while it wasn't showing have nothing left to deal,
    /// and the model asks this one from now on.
    func attach() {
        model.regroup.handledRevision = model.sortRevision
        model.gallery = self
    }

    /// The gallery leaves: its own scrolling stops where it is. If the model still asks this one
    /// (a gallery fading out after a newer one appeared leaves that one be), it lets go, and the
    /// jump buttons go with it.
    func detach() {
        stopMotions()
        guard model.gallery === self else { return }
        model.gallery = nil
        model.canJumpUp = false
        model.canJumpDown = false
    }

    // MARK: Layout and placement

    /// The group's masonry, computed once per content, width and column count.
    func layout(_ section: GallerySection, width: CGFloat, columns: Int, revision: Int) -> Masonry {
        let key = LayoutKey(width: width, columns: columns, revision: revision)
        if let cached = layouts[section.id], cached.key == key { return cached.masonry }
        let masonry = Masonry(aspects: section.items.map { CGFloat($0.aspect) }, width: width, columns: columns)
        layouts[section.id] = (key, masonry)
        return masonry
    }

    private func layout(of id: String) -> Masonry? { layouts[id]?.masonry }

    /// The tiles worth building in a group: what's on screen and a screenful either side, in the
    /// group's own space. Nothing until the group has been laid out once.
    func buildRange(for id: String) -> ClosedRange<CGFloat>? {
        origins[id].map { GalleryGeometry.buildRange(page: page, originY: $0.y, viewport: viewport) }
    }

    /// Priority at build time. Sample the actual offset without subscribing the
    /// grid to every scroll tick. Tiles promote outstanding requests on entry.
    func visibleRange(for id: String) -> ClosedRange<CGFloat>? {
        guard let origin = origins[id] else { return nil }
        let top = offset - GalleryGeometry.top - origin.y
        return (top - GalleryGeometry.reach)...(top + viewport + GalleryGeometry.reach)
    }

    /// Whether a group's header is within a screenful or two of the view, so its ring is worth a
    /// picture: from its grid's origin, which sits just below it.
    func isNear(_ id: String) -> Bool {
        origins[id].map { GalleryGeometry.isNear(page: page, originY: $0.y, viewport: viewport) } ?? false
    }

    /// Where a tile is, in the gallery's space: exact, made or not.
    func rect(of id: String) -> CGRect? { placement(id)?.rect }

    /// A tile's exact place in the layout (the gallery's space), its column's depth and its
    /// group's origin.
    private func placement(_ id: String) -> (rect: CGRect, depth: Int, origin: CGPoint)? {
        guard let section = model.sections.first(where: { $0.items.contains { $0.id == id } }),
              let origin = origins[section.id], let masonry = layout(of: section.id),
              let index = section.items.firstIndex(where: { $0.id == id }), masonry.slots.indices.contains(index) else { return nil }
        let slot = masonry.slots[index]
        return (slot.rect.offsetBy(dx: origin.x, dy: origin.y), slot.depth, origin)
    }

    /// Where a tile shows on screen at a scroll offset: its exact place, moved as MasonryGrid
    /// draws its column, by the pointer drift and the scroll drift of its depth.
    func shown(_ id: String, offset: CGFloat) -> CGRect? {
        placement(id).map { GalleryGeometry.drawn($0.rect, depth: $0.depth, originY: $0.origin.y, offset: offset, pointer: pointer, still: still) }
    }

    func drawnTiles(offset: CGFloat) -> [(id: String, frame: CGRect)] {
        let groups = model.sections.compactMap { section -> (items: [MediaItem], origin: CGPoint, masonry: Masonry)? in
            guard let origin = origins[section.id], let masonry = layout(of: section.id) else { return nil }
            return (section.items, origin, masonry)
        }
        return GalleryGeometry.drawnTiles(groups, offset: offset, screen: CGSize(width: width, height: viewport),
                                          pointer: pointer, still: still)
    }

    // MARK: What the gallery tells it

    /// The scroll view moved or changed size.
    func scrolled(from old: Metrics, to metrics: Metrics) {
        if metrics.offset != old.offset { model.scrolled() }
        offset = metrics.offset
        width = metrics.width
        maxOffset = metrics.maxOffset
        if metrics.height != viewport { viewport = metrics.height }
        // Pinned once the switch has gone under the title row.
        let pinned = switchBottom > 0 && switchBottom < metrics.offset - GalleryGeometry.top + GalleryGeometry.titleRow
        if model.sortPinned != pinned { model.sortPinned = pinned }
        let up = metrics.offset > metrics.height, down = metrics.offset < metrics.maxOffset - metrics.height
        if model.canJumpUp != up { model.canJumpUp = up }
        if model.canJumpDown != down { model.canJumpDown = down }
        if !queue.gliding { show(metrics.offset) }
    }

    /// The user scrolling voids every request still outstanding, and gets tiles wherever they
    /// go. Only actual scrolling counts: a finger resting on the trackpad (tracking) moves
    /// nothing, and a glide meeting the content's end can decelerate on its own.
    func phaseChanged(to phase: ScrollPhase) {
        #if DEBUG
        queue.note("phase \(phase)")
        #endif
        guard phase == .interacting else { return }
        wheel.stop()
        endAutoscroll()
        queue.userTookOver()
        model.regroup.cancel()
        show(offset)
    }

    /// The pointer over the gallery, in a view of `size`. During a deal the columns hold still,
    /// so each card lands exactly on its tile; the pointer catches up when it ends.
    func hover(_ phase: HoverPhase, in size: CGSize) {
        let next: CGPoint
        switch phase {
        case .active(let location):
            next = CGPoint(x: location.x / max(size.width, 1) * 2 - 1,
                           y: location.y / max(size.height, 1) * 2 - 1)
        case .ended:
            next = .zero
        }
        if model.regroup.active { deferredPointer = next; return }
        withAnimation(phase == .ended ? .spring(response: 1.2, dampingFraction: 0.8)
                                      : .interactiveSpring(response: 0.9, dampingFraction: 0.9)) { pointer = next }
    }

    /// A deal over (landed, faded or cancelled), and no other started since: its anchor goes with
    /// it, and the pointer catches up.
    func dealEnded() {
        deal.ended()
        guard let next = deferredPointer else { return }
        deferredPointer = nil
        withAnimation(.spring(response: 0.9, dampingFraction: 0.9)) { pointer = next }
    }

    /// A group's grid measured in the layout of `revision`; a late report from an older layout
    /// (a day id that's been reused) is dropped.
    func measuredGrid(_ id: String, frame: CGRect, revision: Int) {
        guard revision == model.contentRevision else { return }
        #if DEBUG
        gridFrames[id] = frame
        #endif
        if origins[id] != frame.origin { origins[id] = frame.origin }
    }

    /// A group's header measured, as its grid is.
    func measuredHeader(_ id: String, frame: CGRect, revision: Int) {
        guard revision == model.contentRevision else { return }
        headerFrames[id] = frame
    }

    /// Where the order switch ends, in the gallery's space.
    func measuredSwitch(bottom: CGFloat) { switchBottom = bottom }

    /// Another section: the selection, at its middle.
    func filterChanged() {
        guard let target = model.selectedID else { return }
        model.regroup.cancel()
        seek(queue.ask(target, anchor: .center, animated: false))
    }

    /// Back from the stage: leave the gallery exactly where it was, unless the stage moved on to
    /// another item; then scroll only as far as needed to show it.
    func stageChanged(onStage: Bool) {
        // The gallery waits behind the stage where the item was opened: a wheel step easing in
        // stops there, and SwiftUI is told so.
        if onStage, let place = wheel.stop() { hold(at: place) }
        if onStage { endAutoscroll() }
        guard !onStage, let target = model.selectedID, target != model.stageOrigin else { return }
        model.regroup.cancel()
        seek(queue.ask(target, anchor: nil, animated: false))
    }

    /// A seek asked for before its group was laid out lands once the group is.
    func originsChanged() {
        if let parked = queue.unpark() { seek(parked) }
    }

    /// No groups, no switch: nothing to pin.
    func sectionsChanged(empty: Bool) {
        if empty { switchBottom = 0; model.sortPinned = false }
    }

    // MARK: What the model asks of it

    /// A new seek ends a deal under way: its cards and anchor belong to the view it left.
    func reveal(_ target: String) {
        #if DEBUG
        queue.note("target \(target)")
        #endif
        model.regroup.cancel()
        seek(queue.ask(target, anchor: .center, animated: true))
    }

    /// A wheel step is the user scrolling, as a trackpad's is: it voids every request still
    /// outstanding and ends a deal under way.
    func wheelStep(lines: CGFloat, at point: CGPoint) -> Bool {
        guard let scrollView = model.window.flatMap({ Self.scrollView(in: $0, at: point) }) else { return false }
        // One animation moves the view at a time: a seek's glide ends where it is.
        if queue.gliding { hold() }
        queue.userTookOver()
        model.regroup.cancel()
        wheel.add(-lines * scrollView.verticalLineScroll, to: scrollView)
        return true
    }

    /// What the pointer is over once the gallery is still: the folder's cover, checked first, or
    /// a tile.
    func underPointer() -> (id: String, cover: Bool)? {
        // A harness run's window floats, unseen, over the person's work: their pointer is nowhere
        // in it. The run's own is where it put the hover, so a rest keeps that (a check that needs
        // another sets the model's underPointerOverride).
        guard Launch.snapshots == nil else { return model.hoveredID.map { ($0, model.hoveringCover) } }
        guard let window = model.window, let content = window.contentView else { return nil }
        let spot = window.mouseLocationOutsideOfEventStream
        guard content.frame.contains(spot), Self.scrollView(in: window, at: spot) != nil else { return nil }
        // From the window's space (AppKit's, from the bottom) to the gallery's own.
        let point = CGPoint(x: spot.x - GalleryGeometry.gutter, y: content.frame.height - spot.y - GalleryGeometry.top + offset)
        if let cover = model.cover, model.coverFrame?.contains(point) == true { return (cover.id, true) }
        return model.frames.first { $0.value.contains(point) }.map { ($0.key, false) }
    }

    // MARK: What the deal asks of it

    /// A deal holds the view still: a wheel step easing in, or middle-click scrolling, stops
    /// where it is; then what's on screen is taken.
    func captureForDeal() {
        stopMotions()
        deal.capture()
    }

    /// The wheel and middle-click scrolling stop where they are.
    private func stopMotions() {
        wheel.stop()
        endAutoscroll()
    }

    /// Every request still outstanding is void.
    func voidRequests() { queue.userTookOver() }

    /// The view at once at `y`, its tiles built there.
    func snap(to y: CGFloat) {
        let y = nudged(y)
        show(y)
        position.scrollTo(y: y)
    }

    /// A tile, brought into view at once and only as far as needed.
    func show(tile id: String) {
        seek(queue.ask(id, anchor: nil, animated: false))
    }

    // MARK: Seeks

    /// Scroll to a tile: one jump to where the exact layout says it is. With no anchor, scroll
    /// only as far as needed to show it. A seek no longer current does nothing.
    private func seek(_ seek: SeekQueue.Seek, attempt: Int = 0) {
        #if DEBUG
        queue.note("seek \(seek.id) r\(seek.request) cur \(queue.request) gl \(queue.gliding) rect \(rect(of: seek.id)?.minY ?? -1)")
        #endif
        guard queue.admit(seek) else { return }
        // Nothing older moves the view on meanwhile: not while this one waits for its group, nor
        // when it has nowhere to go (a wheel step's pending glide included).
        if let place = wheel.stop() { hold(at: place) }
        endAutoscroll()
        guard let target = destination(seek) else {
            // Its group isn't laid out yet: try again when one is, and shortly regardless, for a
            // couple of seconds. An item no longer shown is let go.
            guard attempt < 20, model.sections.contains(where: { $0.items.contains { $0.id == seek.id } }) else { return }
            queue.park(seek)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                if let parked = queue.unpark() { self.seek(parked, attempt: attempt + 1) }
            }
            return
        }
        if seek.anchor == nil, target == offset { return }
        jump(to: target, for: seek)
    }

    /// Where the view should be for a seek, from the geometry as it is now: nil while the
    /// tile's group isn't laid out, where it already is when an anchorless seek's tile shows,
    /// and never past either end, where the scroll view would bounce.
    private func destination(_ seek: SeekQueue.Seek) -> CGFloat? {
        guard let rect = rect(of: seek.id) else { return nil }
        let y = seek.anchor == nil
            ? GalleryGeometry.reveal(top: rect.minY + GalleryGeometry.top, bottom: rect.maxY + GalleryGeometry.top, offset: offset, viewport: viewport)
            : rect.midY + GalleryGeometry.top - viewport / 2
        return maxOffset > 0 ? min(max(0, y), maxOffset) : max(0, y)
    }

    /// Builds the tiles around a scroll offset.
    private func show(_ offset: CGFloat) {
        let next = Int(max(0, offset) / GalleryGeometry.pageHeight)
        if next != page { page = next }
    }

    /// Scroll to a point: a short way glides, through tiles built before it starts from both
    /// its ends; a long way goes at once. Once it should have landed, what waited behind the
    /// glide goes; or, while this is still the latest request, its tile is placed again from
    /// the geometry as it is then (a section change lays everything out anew a moment later)
    /// and the view sent there, until it stays.
    private func jump(to y: CGFloat, for seek: SeekQueue.Seek, check: Int = 0) {
        // A seek takes the view from a wheel step still easing in, or from middle-click scrolling.
        wheel.stop()
        endAutoscroll()
        let target = nudged(y)
        let glides = check == 0 && seek.animated && !still && abs(target - offset) <= viewport
        #if DEBUG
        queue.note("jump r\(seek.request) from \(offset) to \(target) \(glides ? "glide" : "instant")")
        #endif
        var glide: Int?
        if glides {
            // A page at the upper end covers both: the window reaches a screenful above, two below.
            show(min(offset, target))
            glide = queue.startGlide()
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.45)) { position.scrollTo(y: target) }
        } else {
            show(target)
            position.scrollTo(y: target)
        }
        Task { @MainActor [weak self, glide] in
            try? await Task.sleep(for: .milliseconds(glides ? 470 : 120))
            // A gallery gone has nothing left to check; one still here sees its check through.
            guard let self else { return }
            // A glide is over when the view has arrived; the scroll phase can stay "animating"
            // long after a short one, so it isn't asked.
            if glides {
                for _ in 0..<24 where abs(offset - min(target, maxOffset)) > 1 {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            #if DEBUG
            queue.note("check r\(seek.request) g\(glide ?? -1) cur \(queue.request) gl \(queue.gliding) wait \(queue.waiting?.id ?? "-") offset \(offset)")
            #endif
            if let glide, let next = queue.endGlide(glide) {
                self.seek(next)
                return
            }
            guard queue.isCurrent(seek.request) else {
                if !queue.gliding { show(offset) }
                return
            }
            if let goal = destination(seek), abs(offset - goal) > 2, check < 5 {
                jump(to: goal, for: seek, check: check + 1)
            } else {
                show(offset)
            }
        }
    }

    /// The very top, or the end. From afar it goes at once to a screen short of there, built
    /// around it, then eases the rest of the way in as a wheel step does; under Reduce Motion
    /// it goes all the way at once. It voids every request still outstanding, as scrolling does.
    func jumpToEdge(top: Bool) {
        guard let window = model.window, let content = window.contentView,
              let scrollView = Self.scrollView(in: window, at: CGPoint(x: content.frame.midX, y: content.frame.midY)) else { return }
        wheel.stop()
        endAutoscroll()
        if queue.gliding { hold() }
        queue.userTookOver()
        model.regroup.cancel()
        let (goal, near) = GalleryGeometry.edgeApproach(top: top, offset: offset, maxOffset: maxOffset,
                                                         viewport: viewport, still: still)
        if abs(near - offset) > 1 {
            show(near)
            position.scrollTo(y: nudged(near))
        }
        guard near != goal else { return }
        // Once the view is there, a frame or two on. Whatever stops the wheel meanwhile (a step,
        // a seek, a deal, an item opening, the trackpad, the gallery leaving) drops it.
        wheel.glide(to: goal, in: scrollView, after: .milliseconds(34))
    }

    /// Sets SwiftUI's scroll position to where the view is (or `place`), with no animation: it
    /// replaces a scroll animation under way, and a place the wheel left behind. One SwiftUI
    /// already has stays as it is.
    private func hold(at place: CGFloat? = nil) {
        let place = place ?? offset
        guard abs(place - requested) >= 0.25 else { return }
        requested = place
        withTransaction(\.disablesAnimations, true) { position.scrollTo(y: place) }
    }

    /// Setting the same point twice is no change to SwiftUI, so a repeat is moved half a point.
    private func nudged(_ y: CGFloat) -> CGFloat {
        let target = abs(y - requested) < 0.25 ? (y >= 0.5 ? y - 0.5 : y + 0.5) : y
        requested = target
        return target
    }

    // MARK: Middle-click scrolling

    /// Middle-click scrolling's events. The middle button pressed over the gallery starts it, as
    /// the user scrolling does: every request still outstanding is void. Once it runs, any click
    /// or key ends it, and a click or Esc goes no further; so does letting go of a middle button
    /// held a while or moved with. A wheel ends it and scrolls on.
    func autoscroll(_ event: NSEvent) -> Bool {
        guard auto.active else {
            guard event.type == .otherMouseDown, event.buttonNumber == 2, !model.onStage, !model.shortcuts,
                  let window = model.window, window.isKeyWindow, let content = window.contentView,
                  let scrollView = Self.scrollView(in: window, at: event.locationInWindow) else { return false }
            beginAutoscroll(in: scrollView, from: window.convertPoint(toScreen: event.locationInWindow), when: event.timestamp,
                            at: CGPoint(x: event.locationInWindow.x, y: content.frame.height - event.locationInWindow.y))
            return true
        }
        switch event.type {
        case .otherMouseUp:
            let release = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            if event.buttonNumber == 2, auto.endsOnRelease(at: release, when: event.timestamp) { endAutoscroll() }
            return true
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            endAutoscroll()
            return true
        case .keyDown:
            endAutoscroll()
            return Keystroke(event) == .escape
        default:
            endAutoscroll()
            return false
        }
    }

    /// From `press` (on screen) at `time` (the event's); `anchor`, in the window from its top
    /// left, places the mark, which is this gallery's until it ends.
    func beginAutoscroll(in scrollView: NSScrollView, from press: CGPoint, when time: TimeInterval, at anchor: CGPoint) {
        wheel.stop()
        if queue.gliding { hold() }
        queue.userTookOver()
        model.regroup.cancel()
        auto.start(in: scrollView, from: press, when: time)
        model.autoscrollAnchor = anchor
        model.autoscrollOwner = self
    }

    /// Ends middle-click scrolling where it is, and tells SwiftUI that place. The mark goes only
    /// if it's this gallery's: another may have started its own since.
    private func endAutoscroll() {
        if let place = auto.stop() { hold(at: place) }
        guard model.autoscrollOwner === self else { return }
        model.autoscrollOwner = nil
        if model.autoscrollAnchor != nil { model.autoscrollAnchor = nil }
    }

    /// The gallery's scroll view under a window point: the first around it that scrolls up and
    /// down (the day rings' row, inside it, only scrolls sideways). None over the chrome.
    private static func scrollView(in window: NSWindow, at point: CGPoint) -> NSScrollView? {
        var view = window.contentView?.hitTest(point)
        while let current = view {
            if let scrollView = current as? NSScrollView, let document = scrollView.documentView,
               document.frame.height > scrollView.contentView.bounds.height + 1 { return scrollView }
            view = current.superview
        }
        return nil
    }

    // MARK: The harness: what it sets, reads and asks

    #if DEBUG
    /// What's on screen, in the space tiles report their frames in.
    var visibleRect: CGRect { CGRect(x: -1e6, y: offset - GalleryGeometry.top, width: 2e6, height: viewport) }

    /// Where a tile is drawn on screen now.
    func shownRect(_ id: String) -> CGRect? { shown(id, offset: offset) }

    var range: (offset: CGFloat, max: CGFloat) { (offset, maxOffset) }

    /// Whether the scroll is gliding to a tile.
    var gliding: Bool { queue.gliding }

    /// The gallery's own account of a tile's place, and its latest scroll decisions.
    func describePlace(_ id: String) -> String {
        let section = model.sections.first { $0.items.contains { $0.id == id } }
        return "rect \(rect(of: id).map { "\($0.minY)" } ?? "nil") origin \(section.flatMap { origins[$0.id] }.map { "\($0.y)" } ?? "nil")"
            + " grid \(section.flatMap { gridFrames[$0.id] }.map { "\($0.minY)" } ?? "nil") page \(page) offset \(offset) max \(maxOffset)"
            + " window \(section.flatMap { buildRange(for: $0.id) }.map { "\($0)" } ?? "nil") gliding \(queue.gliding) viewport \(viewport)"
            + "\n  " + queue.log.suffix(30).joined(separator: "\n  ")
    }

    /// The pointer where the harness puts it; during a deal, once it ends.
    func debugPoint(_ value: CGPoint?) {
        if model.regroup.active { deferredPointer = value ?? .zero } else { pointer = value ?? .zero }
    }

    /// The very top, at once.
    func debugScrollToTop() {
        queue.userTookOver()
        show(0)
        position.scrollTo(y: nudged(0))
    }

    /// Middle-click scrolling from the window's middle, the pointer `distance` below the still
    /// point (nil ends it).
    func autoscroll(distance: CGFloat?) {
        guard let distance else {
            endAutoscroll()
            auto.pointer = { NSEvent.mouseLocation }
            auto.showsCursor = true
            return
        }
        guard let window = model.window, let content = window.contentView,
              let scrollView = Self.scrollView(in: window, at: CGPoint(x: content.frame.midX, y: content.frame.midY)) else { return }
        auto.showsCursor = false
        auto.pointer = { CGPoint(x: 0, y: -distance) }
        beginAutoscroll(in: scrollView, from: .zero, when: ProcessInfo.processInfo.systemUptime,
                        at: CGPoint(x: content.frame.midX, y: content.frame.midY))
    }
    #endif
}
