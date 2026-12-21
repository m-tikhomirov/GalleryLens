import LensKit
import MediaIndex
import SwiftUI

/// One card of the deck: the live front (photo with its Live motion, a video with controls, or a
/// file that can't be shown) or a neighbour showing its still.
struct DeckCard: View {
    let model: ViewerModel
    let show: Slideshow?
    let item: MediaItem
    let offset: Int
    let size: CGSize
    var full = false
    @State private var thumbnail: CGImage?
    @State private var representation: Thumbnail.Representation?
    /// Which revision `representation` describes: a changed package doesn't inherit its old
    /// permission to show a live preview.
    @State private var loadedKey: ThumbnailKey?
    @State private var hovering = false
    @State private var pinch: CGFloat?
    @Environment(\.palettes) private var palettes
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let front = offset == 0
        let failed = model.failed(item)
        let tone = palettes?[item] ?? Palette.placeholder(for: item.id)
        let photo = !failed && (item.kind == .still || item.kind == .live)
        let zooms = front && photo && show == nil
        // A video whose player view isn't there yet answers double clicks here; once it is,
        // the player's own recognizer does (clicks pass through the poster to it).
        let waitingVideo = !failed && item.kind == .video && !(model.playback.item?.id == item.id && model.playback.player != nil)
        // A live document preview keeps its own clicks; any other non-photo card answers here.
        let live = loadedKey == ThumbnailKey(item) && PreviewPolicy.showsLive(item, representation: representation)
        let otherFace = !failed && (item.kind == .audio || item.kind == .other || (item.kind == .document && !live))
        let tilt: Double = zooms && !reduceMotion && !full ? 3 : 0
        // Full screen has no card: no corners, rim, glow or shadow.
        let radius: CGFloat = full ? 0 : 30

        Lens.FloatingCard(cornerRadius: radius, glow: failed || full ? .clear : tone.glow, tilt: tilt,
                           interactive: tilt > 0, shadow: full ? .none : front ? .full : .light, plain: full) {
            content(front: front, failed: failed, tone: tone)
                .frame(width: size.width, height: size.height)
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .top) {
            // Drag a photo out as a file (vertically, or with Option); sideways drags are swipes.
            // A document exports only from its chip, so selecting its text never starts a drag.
            if front, !failed, item.kind != .document {
                FileDragSource(item: item, enabled: !model.zoom.active, swipeEnabled: true,
                               keepOut: { model.musicPanelContains($0) })
                    .frame(height: item.kind == .video && show == nil ? size.height * 0.62 : size.height)
            }
        }
        .overlay(alignment: .bottom) {
            if front, item.kind == .audio, !failed {
                MusicPanel(model: model, item: item, image: item.metadata.artwork ? thumbnail : nil,
                           tone: palettes?[item] ?? Palette.placeholder(for: item.id))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.musicPanelFrame = $0 }
                    .onDisappear { model.musicPanelFrame = nil }
                    .padding(16)
                    .frame(maxWidth: 460)
            }
        }
        .overlay(alignment: .top) {
            if front, !full { cardChrome(failed: failed) }
        }
        .overlay {
            if front, let show, show.paused {
                // Paused: a big play button on glass.
                Image(systemName: "play.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .frame(width: 84, height: 84)
                    .glassSurface(Circle(), frost: LensTheme.frostOnPhoto)
                    .environment(\.colorScheme, .dark)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            if !front { neighbourHint }
        }
        .modifier(DeckFan(offset: offset, hovering: hovering, still: reduceMotion, dark: scheme == .dark))
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .onHover { inside in withAnimation(.lift) { hovering = inside } }
        // A neighbour comes forward on a click. A double click on the front photo is full
        // screen, Option-double-click zooms to actual pixels; a video's own host sees its double
        // clicks, and its controls keep every other click.
        .gesture(TapGesture().onEnded { model.step(offset) }, including: front ? .subviews : .all)
        .gesture(SpatialTapGesture(count: 2).onEnded { value in
            model.doubleClicked(option: NSEvent.modifierFlags.contains(.option),
                                at: CGPoint(x: value.location.x - size.width / 2, y: value.location.y - size.height / 2))
        }, including: front && (photo || waitingVideo || otherFace) ? .all : .subviews)
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            let start = pinch ?? model.zoom.scale
            pinch = start
            model.setZoom(start * value.magnification,
                          anchor: CGPoint(x: (value.startAnchor.x - 0.5) * size.width, y: (value.startAnchor.y - 0.5) * size.height))
        }.onEnded { _ in pinch = nil }, including: zooms ? .all : .subviews)
        .onLongPressGesture(minimumDuration: 0.3, maximumDistance: 6) {
            if front, item.kind == .live, model.canPlay { model.playback.playLive() }
        }
        .contextMenu { if front { ItemMenu(model: model, item: item) } }
        .help(front && photo ? hint : "")
        .task(id: ThumbnailKey(item)) {
            guard let image = await model.thumbnail(item) else { return }
            palettes?.remember(image, for: item)
            thumbnail = image.image
            representation = image.representation
            loadedKey = ThumbnailKey(item)
        }
        .accessibilityElement(children: front ? .contain : .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(front ? [] : .isButton)
        .accessibilityAction { if !front { model.step(offset) } }
    }

    @ViewBuilder
    private func content(front: Bool, failed: Bool, tone: Palette) -> some View {
        if failed {
            FailedCard(model: model, item: item, tone: tone, isFront: front)
        } else {
            switch item.kind {
            case .video:
                video(front: front, tone: tone)
            case .document:
                if front, loadedKey == ThumbnailKey(item), PreviewPolicy.showsLive(item, representation: representation) {
                    // A new revision is a new preview, not the old one kept on screen.
                    DocumentPreviewHost(model: model, url: item.url)
                        .id(ThumbnailKey(item))
                } else {
                    DocumentFace(item: item, image: thumbnail, representation: representation, tone: tone,
                                 dark: scheme == .dark, compact: !front)
                }
            case .audio:
                MusicFace(image: thumbnail, representation: representation, artwork: item.metadata.artwork, tone: tone)
            case .other:
                FileFace(model: model, item: item, image: thumbnail, tone: tone, isFront: front)
            case .still, .live:
                photo(front: front, tone: tone)
            }
        }
    }

    private func photo(front: Bool, tone: Palette) -> some View {
        ZStack {
            Lens.MeshArt(palette: tone)
            if let image = model.deck.images[item.id] ?? thumbnail {
                // Full screen fits the picture, so a decoded image's rounding never loses an edge.
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: full ? .fit : .fill)
                    .allowedDynamicRange(model.preferences.hdr ? .high : .standard)
            }
            if front, model.playback.item?.id == item.id, model.playback.playingLive {
                if let live = model.playback.livePhoto {
                    LivePhotoHost(photo: live, muted: model.playback.muted) { ended in
                        if model.playback.livePhoto === ended { model.playback.stopLive() }
                    }
                    .transition(.opacity)
                } else if let player = model.playback.player {
                    MotionHost(player: player)
                        .transition(.opacity)
                }
            }
        }
        .modifier(Drift(seed: item.id, duration: Double(model.preferences.interval),
                        paused: show?.paused ?? true, still: reduceMotion || show == nil || !front))
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: model.playback.playingLive)
    }

    /// Only the front card hosts AVKit. During a step the outgoing card takes its
    /// poster back immediately, while the deck continues animating its geometry.
    private func video(front: Bool, tone: Palette) -> some View {
        let player = front && model.playback.item?.id == item.id ? model.playback.player : nil
        return ZStack {
            if let player {
                VideoUnderPoster(player: player, hdr: model.preferences.hdr, controls: show == nil,
                                 doubleClick: { model.doubleClicked(option: false) },
                                 steppingAway: { [weak model, id = item.id] in
                                     guard let model else { return false }
                                     return model.onStage && !model.fullScreen && model.selectedID != id
                                 }) {
                    videoPoster(front: true, loading: true, tone: tone)
                }
                .id(ObjectIdentifier(player))
                .transition(.identity)
            } else {
                videoPoster(front: front, loading: false, tone: tone)
                    .transition(.identity)
            }
        }
        .transaction(value: player.map(ObjectIdentifier.init)) { transaction in
            // A view being removed in the selection spring would keep compositing
            // live video behind the leaving poster for the duration of the spring.
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }

    private func videoPoster(front: Bool, loading: Bool, tone: Palette) -> some View {
        ZStack {
            Lens.MeshArt(palette: tone)
            if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable().scaledToFill() }
            Group {
                if loading { ProgressView().controlSize(.small).tint(.white) }
                else { Image(systemName: "play.fill").font(.system(size: front ? 22 : 16)) }
            }
            .foregroundStyle(.white)
            .frame(width: front ? 58 : 44, height: front ? 58 : 44)
            .glassSurface(Circle(), frost: LensTheme.frostOnPhoto)
            .environment(\.colorScheme, .dark)
        }
        .clipped()
        .allowsHitTesting(false)
    }

    /// Story-style chrome along the top of the front card: the slideshow's progress bars, then
    /// when it was taken and, for a Live Photo, its badge.
    private func cardChrome(failed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let show {
                StoryBars(model: model, show: show, item: item)
            }
            HStack(spacing: 8) {
                if item.kind == .document {
                    // The chip is the document's handle: drag it out to export the file.
                    Text(PreviewPolicy.chip(item))
                        .font(.rounded(12, weight: .semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .glassSurface(Capsule(), frost: LensTheme.frostOnPhoto)
                        .overlay(FileDragSource(item: item, enabled: !failed))
                        .help("Drag to export the file")
                } else if let capture = item.metadata.capture {
                    Text(Copy.time(capture))
                        .font(.rounded(12, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .glassSurface(Capsule(), frost: LensTheme.frostOnPhoto)
                }
                if item.kind == .live, !failed { LiveBadge(model: model, interactive: show == nil) }
            }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A chevron on glass when the pointer finds a neighbour: this way.
    private var neighbourHint: some View {
        Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .glassSurface(Circle(), frost: LensTheme.frostOnPhoto)
            .environment(\.colorScheme, .dark)
            .opacity(hovering ? 1 : 0)
            .scaleEffect(hovering ? 1 : 0.8)
            .allowsHitTesting(false)
    }

    /// What a double click does here.
    private var hint: String {
        if full { return "Double-click to leave full screen" }
        return show == nil ? "Double-click for full screen · ⌥ double-click for actual size" : "Double-click for full screen"
    }

    private var label: String {
        var parts = [Copy.kind(item)]
        if let capture = item.metadata.capture { parts.append(Copy.moment(capture)) }
        if offset != 0 { parts.insert(offset < 0 ? "Previous" : "Next", at: 0) }
        return parts.joined(separator: ", ")
    }
}

/// A slow Ken Burns drift while the slideshow plays: a gentle push in, along a direction picked
/// from the item. Holds still while paused, when browsing by hand, and under Reduce Motion.
private struct Drift: ViewModifier {
    let seed: String
    let duration: Double
    let paused: Bool
    let still: Bool
    @State private var start = Date.now
    @State private var pausedAt: Date?
    @State private var pausedFor: TimeInterval = 0

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused || still)) { context in
            let p = still ? 0 : progress(at: context.date)
            content
                .scaleEffect(1 + 0.07 * p)
                .offset(x: direction.dx * p, y: direction.dy * p)
        }
        .onChange(of: paused, initial: true) { _, now in
            if now { pausedAt = pausedAt ?? .now }
            else if let since = pausedAt { pausedFor += Date.now.timeIntervalSince(since); pausedAt = nil }
        }
        .onChange(of: still) { _, now in if !now { start = .now; pausedFor = 0 } }
    }

    private func progress(at date: Date) -> CGFloat {
        let elapsed = (pausedAt ?? date).timeIntervalSince(start) - pausedFor
        return CGFloat(min(1, max(0, elapsed / max(1, duration + 2))))
    }

    private var direction: CGVector {
        let angle = Double(seed.djb2 % 360) * .pi / 180
        return CGVector(dx: cos(angle) * 18, dy: sin(angle) * 12)
    }
}

/// "LIVE" on glass. Hovering it plays the motion; it pulses while the motion plays.
private struct LiveBadge: View {
    let model: ViewerModel
    var interactive = true

    var body: some View {
        let playing = model.playback.playingLive
        HStack(spacing: 6) {
            Image(systemName: "livephoto")
                .font(.system(size: 13, weight: .medium))
                .symbolEffect(.pulse, isActive: playing)
            Text("LIVE")
                .font(.rounded(11, weight: .bold))
                .tracking(1.2)
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .glassSurface(Capsule(), frost: LensTheme.frostOnPhoto)
        .contentShape(Capsule())
        .onHover { inside in if interactive, inside, model.canPlay { model.playback.playLive() } }
        .help(interactive ? "Play Live Photo  P, or press and hold" : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live Photo")
        .accessibilityAddTraits(interactive ? .isButton : [])
        .accessibilityAction { if model.canPlay { model.playback.playLive() } }
    }
}

/// A file that can't be shown: its placeholder, name and Open With.
private struct FailedCard: View {
    let model: ViewerModel
    let item: MediaItem
    let tone: Palette
    let isFront: Bool

    var body: some View {
        ZStack {
            Lens.MeshArt(palette: tone)
            VStack(spacing: 14) {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: isFront ? 46 : 32, weight: .light))
                if isFront {
                    VStack(spacing: 3) {
                        Text(item.name)
                            .font(.rounded(15, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("GalleryLens can't open this file.")
                            .font(.rounded(12.5))
                            .opacity(0.8)
                    }
                    Lens.PillButton(title: "Open With…", symbol: "arrow.up.forward.app") { model.openWith(item) }
                }
            }
            .padding(24)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
    }
}
