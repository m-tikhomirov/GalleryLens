import LensKit
import MediaIndex
import SwiftUI

/// The open folder as a glass chip in the title row, top left.
/// Hover and recent folders split out of it as droplets; pick one and it opens.
struct FolderCluster: View {
    let model: ViewerModel
    @Namespace private var namespace
    @State private var expanded = false

    var body: some View {
        let recents = model.preferences.recents.filter { $0.standardizedFileURL != model.folder?.standardizedFileURL }.prefix(4)
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 9) {
                        FolderAvatar(model: model, url: model.folder, size: 28)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(model.folder?.lastPathComponent ?? "GalleryLens")
                                .font(.rounded(12.5, weight: .semibold))
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.rounded(10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .frame(maxWidth: 220, alignment: .leading)
                        .fixedSize()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 12)
                    .frame(height: 36)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassSurface(Capsule(), frost: LensTheme.frostThin, interactive: true)
                .glassEffectID("folder", in: namespace)
                .accessibilityLabel(model.folder.map { "\($0.lastPathComponent), \(subtitle)" } ?? "GalleryLens")

                if expanded {
                    ForEach(Array(recents), id: \.self) { url in
                        Button { expanded = false; model.open(url) } label: {
                            FolderAvatar(model: model, url: url, size: 28)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassSurface(Circle(), frost: LensTheme.frostThin, interactive: true)
                        .glassEffectID(url.path, in: namespace)
                        .help(url.lastPathComponent)
                        .accessibilityLabel("Open \(url.lastPathComponent)")
                    }
                    Button { expanded = false; model.openFolder() } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassSurface(Circle(), frost: LensTheme.frostThin, interactive: true)
                    .glassEffectID("open", in: namespace)
                    .help("Open Directory…  ⌘O")
                    .accessibilityLabel("Open Directory")
                }
            }
        }
        .onHover { inside in
            withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { expanded = inside }
        }
        .onChange(of: expanded) { _, open in model.folderChipOpen = open }
        #if DEBUG
        .onChange(of: model.debugChipOpen) { _, open in
            withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { expanded = open ?? false }
        }
        #endif
    }

    private var subtitle: String {
        if model.folder == nil { return "No directory open" }
        if model.items.isEmpty { return model.loading ? "Reading…" : "Empty" }
        return Copy.items(model.items.count) + (model.loading ? " · Reading…" : "")
    }
}

/// A folder's face: its first photograph for the open folder, else a mesh in its own colours
/// with its initial, like an account without a picture.
struct FolderAvatar: View {
    let model: ViewerModel
    let url: URL?
    let size: CGFloat
    @State private var image: CGImage?

    var body: some View {
        let cover = url == model.folder ? model.cover : nil
        ZStack {
            Lens.MeshArt(palette: Palette.placeholder(for: url?.path ?? "viewer"))
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Text(url.map { String($0.lastPathComponent.prefix(1)).uppercased() } ?? "")
                    .font(.rounded(size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5))
        .task(id: cover.map { ThumbnailKey($0) }) {
            guard let cover else { image = nil; return }
            image = await model.thumbnail(cover)?.image
        }
        .accessibilityHidden(true)
    }
}

/// Open Folder, appearance, shortcuts and settings as merged glass droplets, top right. Open
/// Folder is the widest, a capsule with its shortcut.
struct UtilityCluster: View {
    let model: ViewerModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 6) {
                Button { model.openFolder() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Open")
                            .font(.rounded(12.5, weight: .medium))
                        Text("⌘O")
                            .font(.rounded(11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassSurface(Capsule(), frost: LensTheme.frostThin, interactive: true)
                .help("Open Directory…  ⌘O")
                .accessibilityLabel("Open Directory")

                Lens.GlassButton(symbol: scheme == .dark ? "sun.max" : "moon", size: 36, help: "Light / dark  ⇧⌘D") {
                    model.preferences.toggleAppearance()
                }
                .accessibilityLabel(scheme == .dark ? "Light appearance" : "Dark appearance")
                Lens.GlassButton(symbol: "command", size: 36, help: "Keyboard shortcuts  ⌘/") {
                    model.shortcuts.toggle()
                }
                .accessibilityLabel("Keyboard Shortcuts")
                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassSurface(Circle(), frost: LensTheme.frostThin, interactive: true)
                .help("Settings  ⌘,")
                .accessibilityLabel("Settings")
            }
        }
    }
}

/// The floating glass dock, holding the library's views: everything, photos, Live
/// Photos and videos. Each is a droplet; the active one widens, says what it is and takes the
/// colour of the photo in focus. The slideshow button sits at its trailing end.
struct Dock: View {
    let model: ViewerModel
    @Environment(\.ambient) private var ambient
    @Environment(\.colorScheme) private var scheme
    @Namespace private var namespace

    var body: some View {
        let filters = model.visibleFilters
        GlassEffectContainer(spacing: 18) {
            HStack(spacing: 8) {
                // Three groups, melted into one bar: the visual sections, music and documents,
                // then everything.
                ForEach(filters) { filter in
                    if filter == .all || (filter == .music || filter == .documents && !filters.contains(.music)),
                       filters.first != filter {
                        Color.clear.frame(width: 4, height: 1)
                    }
                    droplet(filter)
                }
                Color.clear.frame(width: 4, height: 1)
                slideshowButton
            }
            .background(Capsule().fill(LensTheme.frost).padding(-4))
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: model.filter)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: filters)
    }

    private func droplet(_ filter: Filter) -> some View {
        let active = model.filter == filter
        let count = model.count(filter)
        return Button { model.setFilter(filter) } label: {
            HStack(spacing: 8) {
                Image(systemName: filter.symbol)
                    .symbolVariant(active ? .fill : .none)
                    .font(.system(size: 16.5, weight: .medium))
                if active {
                    Text(filter.title)
                        .font(.rounded(13, weight: .semibold))
                        .fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.7, anchor: .leading)))
                }
            }
            .foregroundStyle(active ? Color.white : LensTheme.ink)
            .padding(.horizontal, active ? 18 : 0)
            .frame(minWidth: 46, minHeight: 46)
            .overlay(alignment: .topTrailing) {
                if !active { CountBadge(count: count).offset(x: 6, y: -3) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background(Capsule().fill(active ? AnyShapeStyle(ambient.deep.opacity(0.92)) : AnyShapeStyle(LensTheme.frostThin)))
        .glassEffect(.lens(tint: active ? ambient.deep(scheme).opacity(0.7) : nil, interactive: true), in: .capsule)
        .glassEffectID(filter.rawValue, in: namespace)
        .help("\(filter.title), \(Copy.items(count))  \(filter.shortcut)")
        .accessibilityLabel("\(filter.title), \(Copy.items(count))")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// ▶ at the dock's end: a slideshow of what's showing, from the selection.
    private var slideshowButton: some View {
        let available = !model.slides().isEmpty
        return Button { model.startSlideshow() } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LensTheme.ink)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .background(Circle().fill(LensTheme.frostThin))
        .glassEffect(.regular.interactive(), in: .circle)
        .glassEffectID("slideshow", in: namespace)
        .disabled(!available)
        .opacity(available ? 1 : 0.4)
        .help("Slideshow  ⇧⌘F")
        .accessibilityLabel("Slideshow")
    }
}

/// A droplet's count badge.
private struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 999 ? "999+" : "\(count)")
            .font(.rounded(10, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(LensTheme.inkInverse)
            .padding(.horizontal, 5)
            .frame(minWidth: 17, minHeight: 17)
            .background(Capsule().fill(LensTheme.ink))
            .contentTransition(.numericText(value: Double(count)))
            .allowsHitTesting(false)
    }
}

/// Slowly turning ring in a photo's own palette.
struct StoryRing<Content: View>: View {
    var palette: Palette
    var lineWidth: CGFloat = 2.2
    var turning = true
    @ViewBuilder var content: Content
    @State private var rotation = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .padding(lineWidth + 2.5)
            .overlay {
                Circle()
                    .strokeBorder(palette.ring, lineWidth: lineWidth)
                    .rotationEffect(.degrees(rotation))
            }
            .onAppear {
                guard turning, !reduceMotion else { return }
                withAnimation(.linear(duration: 9).repeatForever(autoreverses: false)) { rotation = 360 }
            }
    }
}
