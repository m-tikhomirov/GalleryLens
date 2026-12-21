import LensKit
import MediaIndex
import SwiftUI

/// A photograph floating on its own shadow and glow. Videos carry their length, Live Photos
/// their badge; hovering shows when it was taken. Files that can't be read stay in place as
/// a placeholder that offers Open With.
struct MediaTile: View {
    let model: ViewerModel
    let item: MediaItem
    let depth: Int
    let visible: Bool
    @State private var image: CGImage?
    @State private var representation: Thumbnail.Representation?
    @State private var palette: Palette?
    /// The last measured frame, and the layout it was measured in. A tile scrolled back into
    /// place reports no geometry change, so it brings this back, if the layout is the same.
    @State private var frame: CGRect?
    @State private var measured = -1
    /// This view's claim on the tile's frame and picture: a newer view's outranks it. Each
    /// appearance after leaving takes a new one; the old one's late reports stay refused.
    @State private var serial = TileSerial.next()
    @State private var released = false
    /// The pointer is over the Live badge, kept mid-scroll too, so the badge can catch up once
    /// the gallery is still.
    @State private var overBadge = false
    /// The pointer is on the tile, kept mid-scroll too; whether it was when the gallery began to
    /// move; and the card's identity, given anew to make it forget a pointer it last saw then.
    @State private var pointerInside = false
    @State private var insideAtScroll = false
    @State private var cardEpoch = 0
    @Environment(\.palettes) private var palettes
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovering = model.isHovered(item.id)
        let selected = model.selectedID == item.id
        let failed = model.failed(item)
        let tone = palette ?? palettes?[item] ?? Palette.placeholder(for: item.id)
        let still = reduceMotion
        // The layout this view was drawn in, and its claim, carried on its frame reports.
        let revision = model.contentRevision
        let claim = serial
        // During a deal, hidden until its card lands on it.
        let hidden = model.regroup.hides(item.id)

        // Mid-scroll the card doesn't turn to the pointer sliding over it; hover holds as it was.
        Lens.FloatingCard(cornerRadius: 22, glow: failed ? .clear : tone.glow, tilt: reduceMotion ? 0 : 8,
                           interactive: !reduceMotion && !model.scrolling, shadow: .light) {
            Color.clear
                .aspectRatio(CGFloat(item.aspect), contentMode: .fit)
                .overlay { artwork(tone, failed: failed, hovering: hovering) }
                .overlay(alignment: .topTrailing) { badges(failed: failed) }
                .overlay(alignment: .topLeading) { if item.kind == .live, !failed { liveBadge } }
                .overlay(alignment: .bottom) { songRow(tone, failed: failed, hovering: hovering) }
                .overlay(alignment: .bottomLeading) { caption(failed: failed, hovering: hovering) }
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
        }
        .id(cardEpoch)
        .background {
            // Keyboard selection, drawn just outside the card so it never covers the photo.
            RoundedRectangle(cornerRadius: 27, style: .continuous)
                .strokeBorder(LensTheme.ink.opacity(selected ? 0.85 : 0), lineWidth: 2.5)
                .padding(-5)
        }
        .blur(radius: reduceMotion || hovering || depth < 2 ? 0 : 0.8)
        .saturation(hovering || depth < 2 ? 1 : 0.9)
        .scaleEffect(hovering ? 1.03 : selected ? 1.015 : 1)
        .zIndex(hovering ? 2 : selected ? 1 : 0)
        .scrollTransition(.interactive) { content, phase in
            content
                .scaleEffect(still || phase.isIdentity ? 1 : 0.9)
                .opacity(phase.isIdentity ? 1 : 0.4)
                .blur(radius: still || phase.isIdentity ? 0 : 6)
        }
        .animation(.lift, value: hovering)
        .animation(.lift, value: selected)
        // During a deal, hidden until its card lands on it, and out of reach meanwhile: no
        // clicks, no drag-out (whose monitor works by frame), nothing for VoiceOver.
        .opacity(hidden ? 0 : 1)
        .allowsHitTesting(!hidden)
        .accessibilityHidden(hidden)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onHover { inside in
            pointerInside = inside
            model.hover(item, inside: inside)
        }
        // Mid-scroll the card doesn't follow the pointer, so one the pointer was on when the
        // gallery began to move, and has left by the time it's still, never saw it leave: it starts
        // afresh, flat, rather than stay turned to where the pointer was.
        .onChange(of: model.scrolling) { _, moving in
            if moving { insideAtScroll = pointerInside } else if insideAtScroll, !pointerInside { cardEpoch &+= 1 }
        }
        .onTapGesture { model.activate(item) }
        .background(FileDragSource(item: item, enabled: !model.onStage && !hidden))
        .contextMenu { ItemMenu(model: model, item: item) }
        // The layout and the claim are part of what's observed: a tile left exactly where it was
        // by a new layout, or back under a fresh claim, still reports its (same) rectangle.
        .onGeometryChange(for: FrameReport.self) { proxy in
            FrameReport(frame: proxy.frame(in: .named(GalleryGeometry.space)), revision: revision, claim: claim)
        } action: { report in
            // Kept for reappearing only once taken: a rejected (obsolete) report is never reused.
            if model.registerFrame(item.id, report.frame, serial: report.claim, revision: report.revision) {
                self.frame = report.frame
                measured = report.revision
            }
        }
        .onAppear {
            // Back after leaving: a new claim, and the frame it had if the layout hasn't changed.
            if released {
                serial = TileSerial.next()
                released = false
            }
            guard let frame else { return }
            if measured != model.contentRevision || !model.registerFrame(item.id, frame, serial: serial, revision: measured) {
                self.frame = nil
            }
        }
        .id(item.id)
        .onScrollVisibilityChange(threshold: 0.001) { onScreen in
            guard onScreen, image == nil, !failed else { return }
            Task { await model.thumbnails.promote(item) }
        }
        .task(id: ThumbnailKey(item)) {
            guard !failed, let thumbnail = await model.thumbnail(item, visible: visible) else { return }
            palettes?.remember(thumbnail, for: item)
            model.regroup.images[item.id] = thumbnail.image
            withAnimation(.easeOut(duration: 0.35)) {
                palette = Palette(thumbnail: thumbnail)
                image = thumbnail.image
                representation = thumbnail.representation
            }
        }
        // Off-screen tiles let go of their pixels (the shared cache decides what to keep)
        // and of their frame, so ↑/↓ only lands on tiles that exist.
        .onDisappear {
            image = nil
            // Its claim is retired either way; its frame and picture go only if it holds them (a
            // newer view of the same tile may).
            released = true
            guard model.releaseFrame(item.id, serial: serial) else { return }
            model.regroup.images[item.id] = nil
            model.preview.stop(owner: model, item: item)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(failed: failed))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.activate(item) }
    }

    /// A video's length, or a document's kind.
    @ViewBuilder
    private func badges(failed: Bool) -> some View {
        if item.kind == .video, !failed { durationBadge }
        if item.kind == .document { chip(PreviewPolicy.chip(item)) }
    }

    /// A song's title and its hover disc share one row: the title gives way.
    @ViewBuilder
    private func songRow(_ tone: Palette, failed: Bool, hovering: Bool) -> some View {
        if item.kind == .audio, !failed {
            HStack(spacing: 0) {
                chip([item.metadata.title ?? item.url.deletingPathExtension().lastPathComponent, item.metadata.artist]
                    .compactMap { $0 }.joined(separator: " · "), truncation: .tail)
                Spacer(minLength: 0)
                if hovering {
                    AudioDisc(image: item.metadata.artwork ? image : nil, tone: tone, spinning: true, size: 22)
                        .padding(10)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
        }
    }

    /// Bottom left: why a file can't be read; a file's name (a document's on hover); a photo's
    /// time on hover. A song's row has its own.
    @ViewBuilder
    private func caption(failed: Bool, hovering: Bool) -> some View {
        if failed {
            failureLabel
        } else if item.kind == .audio {
            EmptyView()
        } else if item.kind == .other || (item.kind == .document && hovering) {
            chip(item.name)
                .transition(.opacity.combined(with: .offset(y: 8)))
        } else if hovering, let capture = item.metadata.capture {
            chip(Copy.time(capture))
                .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }

    @ViewBuilder
    private func artwork(_ tone: Palette, failed: Bool, hovering: Bool) -> some View {
        switch item.kind {
        case .document, .other:
            DocumentFace(item: item, image: image, representation: representation, tone: tone, dark: scheme == .dark, compact: true)
                .scaleEffect(hovering ? 1.03 : 1)
        case .audio:
            MusicFace(image: image, representation: representation, artwork: item.metadata.artwork, tone: tone)
                .scaleEffect(hovering ? 1.05 : 1)
                .clipped()
        case .still, .live, .video:
            picture(tone, failed: failed, hovering: hovering)
        }
    }

    private func picture(_ tone: Palette, failed: Bool, hovering: Bool) -> some View {
        let player = !failed && item.kind != .still ? model.preview.current(item, owner: model) : nil
        return ZStack {
            Lens.MeshArt(palette: tone)
            if failed {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.white.opacity(0.8))
            } else if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
            // The muted hover preview (one at a time across the app), over the still.
            if let player {
                MotionHost(player: player)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: player != nil)
        .scaleEffect(hovering && !failed ? 1.05 : 1)
        .clipped()
    }

    private var durationBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "play.fill").font(.system(size: 8.5))
            if let duration = item.metadata.duration {
                Text(Copy.duration(duration))
                    .font(.rounded(11.5, weight: .semibold))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .glassSurface(Capsule(), frost: LensTheme.frostOnPhoto)
        .padding(10)
    }

    /// Hovering the badge plays the motion, muted, in the tile; the tile's tap and tilt still work.
    private var liveBadge: some View {
        let playing = model.preview.current(item, owner: model) != nil
        return Image(systemName: "livephoto")
            .font(.system(size: 13, weight: .medium))
            .symbolEffect(.pulse, isActive: playing)
            .frame(width: 28, height: 28)
            .glassSurface(Circle(), frost: LensTheme.frostOnPhoto)
            .contentShape(Circle())
            .onHover { inside in
                overBadge = inside
                guard !model.scrolling else { return }
                if inside { model.preview.start(item, owner: model) }
                else { model.preview.stop(owner: model, item: item) }
            }
            // Mid-scroll the badge waits, as the tile does; once the gallery is still it plays if the
            // pointer rests on it, and stops if the pointer left meanwhile.
            .onChange(of: model.scrolling) { _, moving in
                guard !moving else { return }
                if overBadge { model.preview.start(item, owner: model) }
                else { model.preview.stop(owner: model, item: item) }
            }
            .help("Hover to play")
            .padding(10)
    }

    private var failureLabel: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(item.name)
                .font(.rounded(12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Text("Can't open")
                .font(.rounded(11))
                .opacity(0.75)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassSurface(RoundedRectangle(cornerRadius: 14, style: .continuous), frost: LensTheme.frostOnPhoto)
        .padding(10)
        .help("Open With…")
    }

    /// File names shorten in the middle, keeping their extension; titles at the end.
    private func chip(_ text: String, truncation: Text.TruncationMode = .middle) -> some View {
        Text(text)
            .font(.rounded(12, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(truncation)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .glassSurface(Capsule(), frost: LensTheme.frostOnPhoto)
            .padding(10)
    }

    private func accessibilityText(failed: Bool) -> String {
        if failed { return "\(item.name), can't open" }
        var parts = [Copy.kind(item)]
        if item.kind == .video, let duration = item.metadata.duration { parts.append(Copy.duration(duration)) }
        if let capture = item.metadata.capture { parts.append(Copy.moment(capture)) } else { parts.append(item.name) }
        return parts.joined(separator: ", ")
    }
}

/// Numbers tile views as they're made: a newer view of a tile outranks an older one.
@MainActor private enum TileSerial {
    private static var last = 0
    static func next() -> Int {
        last &+= 1
        return last
    }
}

/// A tile's frame with the layout it was measured in and the claim it reports under.
private struct FrameReport: Equatable {
    let frame: CGRect
    let revision: Int
    let claim: Int
}
