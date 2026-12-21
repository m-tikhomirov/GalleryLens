import CoreImage
import LensKit
import MediaIndex
import SwiftUI

/// One folder window: no sidebar and no title. The photograph in focus fills the window; the
/// folder chip, utilities and dock float over it on glass, and anything opened comes forward
/// over the gallery.
struct ViewerRoot: View {
    @Bindable var model: ViewerModel
    @State private var palettes = PaletteStore()
    @State private var dropping = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let focusItem = model.focus
        let palette = focusItem.flatMap { palettes[$0] } ?? (focusItem.map { Palette.placeholder(for: $0.id) } ?? .neutral)
        let showingGallery = !model.items.isEmpty
        let immersive = model.onStage && showingGallery
        let sheet = model.shortcuts

        ZStack {
            Backdrop(model: model, item: focusItem, palette: palette)

            ZStack {
                if showingGallery {
                    // Stays in place under the viewer, so its scroll position survives the visit.
                    GalleryView(model: model)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: AnyTransition(Lens.DepthTransition(scaleIn: 0.94, scaleOut: 1.03, blur: 16)),
                            removal: .opacity))
                } else {
                    EmptyStateView(model: model, dropping: dropping)
                        .transition(reduceMotion ? .opacity : AnyTransition(Lens.DepthTransition()))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(reduceMotion ? 1 : immersive ? 0.94 : sheet ? 0.985 : 1)
            .blur(radius: immersive ? 24 : sheet ? 8 : 0)
            .opacity(immersive ? 0 : sheet ? 0.3 : 1)
            .allowsHitTesting(!immersive)
            .accessibilityHidden(immersive)

            WindowDragStrip()

            if let anchor = model.autoscrollAnchor {
                AutoscrollMark()
                    .position(anchor)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }

            Chrome(model: model, showingGallery: showingGallery)
                .opacity(immersive || sheet ? 0 : 1)
                .blur(radius: immersive && !reduceMotion ? 10 : 0)
                .allowsHitTesting(!immersive)
                .accessibilityHidden(immersive)

            if immersive {
                // Browsing and the slideshow are one deck, so starting a show from an open
                // photo keeps it where it is.
                ViewerDeck(model: model, show: model.slideshow)
                    .transition(reduceMotion ? .opacity : AnyTransition(Lens.DepthTransition(scaleIn: 0.92, scaleOut: 1.03, blur: 24)))
                    .scaleEffect(sheet && !reduceMotion ? 0.985 : 1)
                    .blur(radius: sheet ? 8 : 0)
                    .opacity(sheet ? 0.3 : 1)
                    .zIndex(5)
            }

            if sheet {
                ShortcutsSheet(model: model)
                    .transition(reduceMotion ? .opacity : AnyTransition(Lens.DepthTransition(scaleIn: 0.96, scaleOut: 0.98, blur: 10)))
                    .zIndex(20)
            }
        }
        .animation(.settle, value: showingGallery)
        .animation(.settle, value: model.shortcuts)
        .animation(.easeOut(duration: 0.15), value: model.autoscrollAnchor == nil)
        .animation(.settle, value: model.onStage)
        .animation(.settle, value: model.slideshow != nil)
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 600)
        // An empty, invisible toolbar gives the title row its full height, so the traffic
        // lights sit level with the floating glass controls.
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                .sharedBackgroundVisibility(.hidden)
        }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // In full screen a toolbar stays on screen, a band over the top of the photo and over
        // the controls that sit there; this one comes down with the menu bar only.
        .windowToolbarFullScreenVisibility(.onHover)
        .environment(\.ambient, palette)
        .environment(\.palettes, palettes)
        .tint(palette.accent(scheme))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            model.open(url)
            return true
        } isTargeted: { dropping = $0 }
    }
}

/// The blurred photograph behind everything. Follows the hovered tile, else the selection.
private struct Backdrop: View {
    let model: ViewerModel
    let item: MediaItem?
    let palette: Palette
    @Environment(\.palettes) private var palettes
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let focus = item.map { Focus(item: $0, palette: palette) } ?? .empty
        Lens.ImmersiveBackdrop(focus: focus, drifts: !reduceMotion) { [item] _ in
            guard let item, let thumbnail = await model.thumbnail(item) else { return nil }
            palettes?.remember(thumbnail, for: item)
            return CIImage(cgImage: thumbnail.image)
        }
        .task(id: item.map { ThumbnailKey($0) }) {
            // The selected photo may be scrolled out of view, so no tile has measured its colours.
            guard let item, palettes?[item] == nil, let thumbnail = await model.thumbnail(item) else { return }
            palettes?.remember(thumbnail, for: item)
        }
    }
}

/// The title bar is hidden, so give the top edge back its drag behaviour.
private struct WindowDragStrip: View {
    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Where a middle click started scrolling: the still point, marked as browsers mark it.
private struct AutoscrollMark: View {
    var body: some View {
        Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(LensTheme.ink)
            .frame(width: 30, height: 30)
            .glassSurface(Circle())
            .accessibilityHidden(true)
    }
}

/// Bottom right, level with the dock: up to the gallery's top and down to its end, each only
/// while there's more than a screen to go that way.
private struct EdgeButtons: View {
    let model: ViewerModel

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if model.canJumpUp {
                    Lens.GlassButton(symbol: "arrow.up.to.line", size: 40, help: "Go to Top  ⌘↑") { model.gallery?.jumpToEdge(top: true) }
                        .accessibilityLabel("Go to Top")
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                if model.canJumpDown {
                    Lens.GlassButton(symbol: "arrow.down.to.line", size: 40, help: "Go to Bottom  ⌘↓") { model.gallery?.jumpToEdge(top: false) }
                        .accessibilityLabel("Go to Bottom")
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: model.canJumpUp)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: model.canJumpDown)
    }
}

/// The folder chip, top left; the utilities, top right; the dock, bottom centre.
private struct Chrome: View {
    let model: ViewerModel
    let showingGallery: Bool
    /// Where the folder chip ends and the utilities begin: the pinned order switch gets what's
    /// left between them, centred on the window.
    @State private var folderEnd: CGFloat = 0
    @State private var utilitiesStart: CGFloat = .infinity

    var body: some View {
        GeometryReader { geo in
        ZStack {
            if model.folder != nil {
                FolderCluster(model: model)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { folderEnd = $0 }
                    .padding(.leading, 84)
                    .padding(.top, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
            }
            UtilityCluster(model: model)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { utilitiesStart = $0 }
                .padding(.trailing, 16)
                .padding(.top, 9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            if showingGallery, model.sortPinned {
                // Rises into the middle of the title row; steps aside, and lets clicks through,
                // while the folder chip is open over it. The chip never moves for it.
                let side = max(folderEnd, geo.size.width - min(utilitiesStart, geo.size.width)) + 16
                PinnedSortSwitch(model: model)
                    .frame(maxWidth: max(0, geo.size.width - side * 2))
                    .padding(.top, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .opacity(model.folderChipOpen ? 0 : 1)
                    .allowsHitTesting(!model.folderChipOpen)
                    .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity).combined(with: .scale(scale: 0.92)),
                                            removal: .offset(y: 14).combined(with: .opacity)))
            }
            if showingGallery {
                Dock(model: model)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity.combined(with: .offset(y: 24)))
                EdgeButtons(model: model)
                    .padding(.trailing, 16)
                    .padding(.bottom, 21)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: model.sortPinned)
        .animation(.easeInOut(duration: 0.2), value: model.folderChipOpen)
        }
    }
}
