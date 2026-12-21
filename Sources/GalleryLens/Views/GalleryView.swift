import LensKit
import MediaIndex
import SwiftUI

/// The folder as a gallery: the cover and stats on top, then one
/// section per day. Columns hang at different depths, drift against the pointer and scroll at
/// slightly different speeds; hovering a photo re-lights the whole window with it.
struct GalleryView: View {
    let model: ViewerModel
    /// Files and days already on screen before the latest folder change. Only the newcomers
    /// arrive in depth; tiles the masonry merely re-flows into another column don't replay it.
    @State private var knownItems = Set<String>()
    @State private var knownDays = Set<String>()
    /// The scroll: its state, what moves it, and the gallery's reactions to its geometry.
    @State private var scroller: GalleryScroller
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.palettes) private var palettes
    private var reduceMotion: Bool {
        #if DEBUG
        model.debugReduceMotion ?? systemReduceMotion
        #else
        systemReduceMotion
        #endif
    }

    init(model: ViewerModel) {
        self.model = model
        _scroller = State(initialValue: GalleryScroller(model: model))
    }

    var body: some View {
        GeometryReader { geo in
            let columns = GalleryGeometry.columns(for: geo.size.width)
            let width = max(1, geo.size.width - GalleryGeometry.gutter * 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    FolderHero(model: model, width: width)
                    // The order switch, between the hero and the first group.
                    if !model.sections.isEmpty {
                        SortSwitch(model: model)
                            .frame(maxWidth: .infinity)
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(GalleryGeometry.space)).maxY } action: { scroller.measuredSwitch(bottom: $0) }
                    }
                    ForEach(model.sections) { section in
                        group(section, width: width, columns: columns)
                    }
                }
                // Only folder changes animate: first reads, filters and selection stay instant.
                .animation(reduceMotion ? .easeInOut(duration: 0.3) : .settle, value: model.watchRevision)
                .coordinateSpace(.named(GalleryGeometry.space))
                .padding(.horizontal, GalleryGeometry.gutter)
                .padding(.top, GalleryGeometry.top)
                .padding(.bottom, GalleryGeometry.bottomInset)
            }
            .scrollPosition(Bindable(scroller).position)
            .onScrollGeometryChange(for: GalleryScroller.Metrics.self) { geometry in
                GalleryScroller.Metrics(offset: geometry.contentOffset.y,
                                        maxOffset: max(0, geometry.contentSize.height - geometry.containerSize.height),
                                        height: geometry.containerSize.height, width: geometry.containerSize.width)
            } action: { old, metrics in
                scroller.scrolled(from: old, to: metrics)
            }
            .onScrollPhaseChange { _, phase in scroller.phaseChanged(to: phase) }
            .overlay { RegroupOverlay(state: model.regroup, still: reduceMotion) }
            .scrollIndicators(.hidden)
            .softEdges()
            .onContinuousHover { phase in
                guard !reduceMotion else { return }
                scroller.hover(phase, in: geo.size)
            }
            .onChange(of: model.regroup.active) { _, active in
                guard !active, !model.regroup.active else { return }
                scroller.dealEnded()
            }
            .onChange(of: columns, initial: true) { _, value in model.columns = value }
            .onChange(of: reduceMotion, initial: true) { _, still in scroller.still = still }
            // A resize reflows the columns under a deal: it ends, its anchor kept in view.
            .onChange(of: geo.size) { _, _ in scroller.deal.resized() }
            // Every change of order or direction deals the gallery anew.
            .onChange(of: model.sortRevision) { _, revision in
                model.regroup.handledRevision = revision
                scroller.deal.run(palettes: palettes)
            }
            .onAppear { scroller.attach() }
            .onDisappear { scroller.detach() }
            #if DEBUG
            .onChange(of: model.debugPointer) { _, value in scroller.debugPoint(value) }
            .onChange(of: model.topRequest) { _, _ in scroller.debugScrollToTop() }
            #endif
            .onChange(of: model.filter) { _, _ in scroller.filterChanged() }
            .onChange(of: model.onStage) { _, onStage in scroller.stageChanged(onStage: onStage) }
            .onChange(of: scroller.origins) { _, _ in scroller.originsChanged() }
            .onChange(of: model.sections.isEmpty) { _, empty in scroller.sectionsChanged(empty: empty) }
            // Runs after the update has rendered, so newcomers were judged against the old sets.
            .onChange(of: model.items, initial: true) { _, items in
                knownItems = Set(items.map(\.id))
                knownDays = Set(items.map(\.day))
            }
        }
    }

    /// A group of the gallery: its header, then its masonry, each reporting where it is. Only
    /// newcomers arrive in depth.
    private func group(_ section: GallerySection, width: CGFloat, columns: Int) -> some View {
        let masonry = scroller.layout(section, width: width, columns: columns, revision: model.contentRevision)
        // Geometry reports carry the layout they were made in; a late one from an
        // older layout (a day id that's been reused) is dropped.
        let revision = model.contentRevision
        // During a deal, the header arrives from behind with its first row (only fades under
        // Reduce Motion), taking no clicks while hidden.
        let hidden = model.regroup.hidesHeader(section.id)
        return VStack(alignment: .leading, spacing: 20) {
            GroupHeader(model: model, section: section, near: scroller.isNear(section.id))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(GalleryGeometry.space)) } action: { frame in
                    scroller.measuredHeader(section.id, frame: frame, revision: revision)
                }
                .opacity(hidden ? 0 : 1)
                .scaleEffect(hidden && !reduceMotion ? 0.95 : 1, anchor: .leading)
                .blur(radius: hidden && !reduceMotion ? 8 : 0)
                .allowsHitTesting(!hidden)
                .accessibilityHidden(hidden)
            MasonryGrid(items: section.items, layout: masonry, width: width, window: scroller.buildRange(for: section.id),
                        visible: scroller.visibleRange(for: section.id), pointer: scroller.pointer,
                        driftLimit: GalleryGeometry.drift, reduceMotion: reduceMotion) { item, depth, visible in
                MediaTile(model: model, item: item, depth: depth, visible: visible)
                    .transition(.asymmetric(insertion: arrival(!knownItems.contains(item.id)),
                                            removal: .identity))
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(GalleryGeometry.space)) } action: { frame in
                scroller.measuredGrid(section.id, frame: frame, revision: revision)
            }
            .padding(.bottom, GalleryGeometry.drift * 2)
        }
        .id(section.id)
        .transition(.asymmetric(insertion: arrival(!knownDays.contains(section.id)),
                                removal: .opacity))
    }

    private func arrival(_ isNew: Bool) -> AnyTransition {
        guard isNew else { return .identity }
        return reduceMotion ? .opacity : AnyTransition(Lens.DepthTransition(scaleIn: 0.9, scaleOut: 1.04, blur: 14))
    }
}
