import LensKit
import MediaIndex
import SwiftUI

/// Opening anything: a deck of cards, fanned both ways. The item comes forward on its own
/// light; the ones before it lean away to the left and the ones after it to the right, smaller,
/// softer and faded, so you always see where you are. Click one, drag, swipe or use the keys to
/// bring it forward. The slideshow is the same deck going on its own, with story progress bars,
/// a slow drift and chrome that steps away while the pointer rests. Info opens beside the photo
/// on glass. Full screen is the front card alone, edge to edge on a canvas of its own light,
/// with the chrome only while the pointer moves.
struct ViewerDeck: View {
    let model: ViewerModel
    let show: Slideshow?
    @State private var drag: CGFloat = 0
    /// Whether the drag in progress began on the live document preview (decided at its start).
    @State private var dragOnControls: Bool?
    /// Full screen shows its chrome for 2 s after the pointer moves.
    @State private var awake = true
    @State private var wakes = 0
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let full = model.fullScreen
            let info = model.preferences.info && show == nil && !full
            // A full-screen video keeps the whole canvas; its AVKit controls own the bottom edge,
            // so the dock comes in along the top instead.
            // Music's panel sits along the bottom too.
            let controls = show == nil && model.selected.map { [.video, .audio].contains($0.kind) && !model.failed($0) } == true
            let layout = DeckLayout(canvas: geo.size, info: info, playing: show != nil, full: full)
            let front = model.selected.map(layout.frontSize) ?? layout.box
            let zoomed = model.zoom.active
            let chrome = show.map(\.controls) ?? (!full || awake)

            ZStack {
                canvas(full: full)

                deck(layout, front: front)
                    // Under Reduce Motion, entering and leaving full screen cross-fade instead of growing.
                    .id(reduceMotion ? AnyHashable(full) : AnyHashable(0))
                    .transition(.opacity)
                    .opacity(zoomed ? 0 : 1)
                    .allowsHitTesting(!zoomed)

                storyBars(full: full, zoomed: zoomed)

                if zoomed, let item = model.selected {
                    ZoomCanvas(model: model, item: item)
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.97)))
                }

                infoPanel(layout, front: front, shown: info && !zoomed)

                chromeLayer(layout, front: front, full: full, zoomed: zoomed, dockOnTop: full && controls,
                            compact: geo.size.width < 1000, visible: chrome)

                ZoomBadge(model: model)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 28)
                    .zIndex(4)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .gesture(swipe)
            .onContinuousHover { _ in
                show?.reveal()
                if full { wake() }
            }
            .animation(.settle, value: zoomed)
            .animation(.settle, value: info)
            .animation(reduceMotion ? .easeInOut(duration: 0.3) : .settle, value: full)
            .animation(.easeInOut(duration: 0.4), value: chrome)
            .onChange(of: full) { _, now in
                if now { wake() } else { NSCursor.setHiddenUntilMouseMoves(false) }
            }
            // When a show ends in full screen, the idle timer is this view's again.
            .onChange(of: show == nil) { _, ended in if ended, full { wake() } }
            .task(id: Idle(wakes: wakes, full: full, showing: show != nil)) {
                guard full, show == nil else { return }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, model.fullScreen, model.slideshow == nil else { return }
                awake = false
                if model.window?.isKeyWindow == true { NSCursor.setHiddenUntilMouseMoves(true) }
            }
            .onChange(of: Viewport(box: layout.box, canvas: geo.size, scale: displayScale), initial: true) { _, viewport in
                model.viewport(card: layout.box, canvas: viewport.canvas, backing: viewport.scale)
            }
        }
        .ignoresSafeArea()
        // Chrome-free while it plays: the traffic lights step away too. Full screen keeps them,
        // so the green button still works.
        .modifier(HidesWindowButtons(window: model.window, hidden: show != nil))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(show == nil ? "Viewer" : "Slideshow")
    }

    /// Under everything: the full-screen canvas, else a veil over the backdrop. A click on it
    /// reveals a show's controls; else it wakes full screen, or goes back.
    @ViewBuilder
    private func canvas(full: Bool) -> some View {
        if full {
            // The photo's own light, hazed in daylight, smoked in the dark.
            FullScreenCanvas(dark: scheme == .dark)
                .contentShape(Rectangle())
                .onTapGesture { if let show { show.reveal() } else { wake() } }
        } else {
            // A veil over the backdrop; a click on it goes back.
            (scheme == .dark ? Color.black.opacity(0.35) : Color.white.opacity(0.25))
                .contentShape(Rectangle())
                .onTapGesture { if let show { show.reveal() } else { model.closeStage() } }
        }
    }

    /// A show's story bars, along the top edge of the screen in full screen.
    @ViewBuilder
    private func storyBars(full: Bool, zoomed: Bool) -> some View {
        if full, let show, !zoomed, let item = model.selected {
            StoryBars(model: model, show: show, item: item)
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .frame(maxHeight: .infinity, alignment: .top)
                .zIndex(2)
        }
    }

    /// The Info panel beside the front card, when it shows.
    @ViewBuilder
    private func infoPanel(_ layout: DeckLayout, front: CGSize, shown: Bool) -> some View {
        if shown, let item = model.selected {
            InfoPanel(model: model, item: item, maxHeight: layout.box.height)
                .frame(width: layout.panelWidth)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.infoPanelFrame = $0 }
                .onDisappear { model.infoPanelFrame = nil }
                .position(x: layout.panelX(front: front, item: item), y: layout.centerY)
                .id(item.id)
                .transition(reduceMotion ? .opacity
                            : AnyTransition(Lens.DepthTransition(scaleIn: 0.95, scaleOut: 0.98, blur: 12)))
                .zIndex(2)
        }
    }

    /// The deck's chrome (the dock, the pager, the close button) unless zoomed; faded out, out of
    /// reach and hidden from VoiceOver while it isn't `visible`.
    @ViewBuilder
    private func chromeLayer(_ layout: DeckLayout, front: CGSize, full: Bool, zoomed: Bool, dockOnTop: Bool,
                             compact: Bool, visible: Bool) -> some View {
        if !zoomed {
            DeckChrome(model: model, show: show, full: full, dockOnTop: dockOnTop, compact: compact,
                       pagerBeside: layout.pagerBeside(front: front, item: model.selected))
                .opacity(visible ? 1 : 0)
                .blur(radius: visible || reduceMotion ? 0 : 6)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
                .zIndex(3)
        }
    }

    private func wake() {
        awake = true
        wakes &+= 1
    }

    /// The fan: up to two items each side of the one in front, following a drag. Full screen
    /// keeps only the front card.
    private func deck(_ layout: DeckLayout, front: CGSize) -> some View {
        // With Info open the panel takes the right side; only what came
        // before stays in view.
        let entries = deckEntries(wide: layout.canvas.width >= 1100)
            .filter { layout.full ? $0.offset == 0 : !layout.info || $0.offset <= 0 }
        let step = AnyTransition(FullScreenStep(forward: model.direction >= 0, still: reduceMotion))
        var sizes: [Int: CGSize] = [:]
        for entry in entries { sizes[entry.offset] = entry.offset == 0 ? front : layout.neighborSize(for: entry.item, front: front) }
        let origin = layout.frontX(item: model.selected)
        return ZStack {
            ForEach(entries) { entry in
                let size = sizes[entry.offset] ?? front
                DeckCard(model: model, show: show, item: entry.item, offset: entry.offset, size: size, full: layout.full)
                    .position(x: origin + layout.x(for: entry.offset, sizes: sizes) + drag,
                              y: layout.centerY + (reduceMotion ? 0 : CGFloat(abs(entry.offset)) * 10))
                    .zIndex(entry.offset == 0 ? 10 : Double(6 - abs(entry.offset) * 2))
                    // Full screen steps arrive from the side they come from.
                    .transition(layout.full ? step : .opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.92)))
            }
        }
        .frame(width: layout.canvas.width, height: layout.canvas.height)
        .animation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.6, dampingFraction: 0.86),
                   value: model.selectedID)
    }

    /// A sideways mouse drag anywhere off the controls swipes; the deck follows the hand with a
    /// little resistance. Zoomed photos pan instead (their canvas has its own drag).
    private var swipe: some Gesture {
        // A drag that begins on a live document preview or a song's controls is theirs (a text
        // selection across a page, a scrub), from its first update to its end, in the deck and
        // in full screen.
        DragGesture(minimumDistance: 12, coordinateSpace: .global).onChanged { value in
            if dragOnControls == nil { dragOnControls = model.dragOnControls(value.startLocation) }
            guard dragOnControls == false, !model.zoom.active,
                  abs(value.translation.width) > abs(value.translation.height) else { return }
            drag = value.translation.width * 0.6
        }.onEnded { value in
            defer { dragOnControls = nil }
            if dragOnControls == false, !model.zoom.active { model.finishDrag(value.translation) }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { drag = 0 }
        }
    }

    /// Two each side when there's room and enough items to fill them without repeating.
    private func deckEntries(wide: Bool) -> [MediaCarousel.Entry] {
        let carousel = model.carousel
        let count = carousel.items.count
        guard count > 2 else { return carousel.entries }
        let reach = wide && count >= 5 ? 2 : 1
        return (-reach...reach).compactMap { offset in carousel.item(at: offset).map { .init(item: $0, offset: offset) } }
    }

    private struct Viewport: Equatable {
        let box: CGSize, canvas: CGSize, scale: CGFloat
    }

    private struct Idle: Hashable {
        let wakes: Int, full: Bool, showing: Bool
    }
}

/// A full-screen step: the next item slides in from the side it comes from, large
/// and soft, while the one leaving sinks back and blurs.
private struct FullScreenStep: Transition {
    let forward: Bool
    let still: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let side: CGFloat = forward ? 1 : -1
        content
            .scaleEffect(still ? 1 : phase == .willAppear ? 1.08 : phase == .didDisappear ? 0.9 : 1)
            .offset(x: still || phase != .willAppear ? 0 : 160 * side)
            .blur(radius: still || phase.isIdentity ? 0 : 24)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

/// The full-screen canvas over the photo's own blurred light: daylight haze, or a smoked
/// vignette.
private struct FullScreenCanvas: View {
    let dark: Bool

    var body: some View {
        ZStack {
            if dark {
                Color.black.opacity(0.25)
                RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: 280, endRadius: 1000)
            } else {
                Color.white.opacity(0.12)
                LinearGradient(colors: [.white.opacity(0.22), .clear, .clear, .white.opacity(0.12)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

/// Chrome-free means the traffic lights too: hidden while the slideshow plays, back after.
private struct HidesWindowButtons: ViewModifier {
    let window: NSWindow?
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { set(hidden: hidden) }
            .onChange(of: hidden) { _, value in set(hidden: value) }
            .onDisappear { set(hidden: false) }
    }

    private func set(hidden: Bool) {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(kind)?.isHidden = hidden
        }
    }
}
