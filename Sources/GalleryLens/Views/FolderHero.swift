import AppKit
import LensKit
import MediaIndex
import SwiftUI

/// The top of the gallery: the folder's cover photograph with its name
/// across it, glass stats floating beside it, and its days as story rings to play.
struct FolderHero: View {
    let model: ViewerModel
    let width: CGFloat
    @State private var image: CGImage?
    /// As a tile does: the pointer on the cover, kept mid-scroll too; whether it was when the
    /// gallery began to move; and the card's identity, given anew to make it forget that pointer.
    @State private var pointerInside = false
    @State private var insideAtScroll = false
    @State private var coverEpoch = 0
    @Environment(\.palettes) private var palettes
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let roomy = width >= 960
        let card = roomy ? CGSize(width: 400, height: 500) : CGSize(width: 320, height: 400)
        let panel = min(roomy ? 520 : 460, width - card.width + 48)
        HStack(alignment: .center, spacing: -48) {
            cover(card)
            stats
                .frame(width: panel)
                .zIndex(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
    }

    // MARK: Cover

    private func cover(_ size: CGSize) -> some View {
        let item = model.cover
        let tone = item.flatMap { palettes?[$0] } ?? Palette.placeholder(for: model.folder?.path ?? "folder")
        return Lens.FloatingCard(cornerRadius: 36, glow: tone.glow, tilt: reduceMotion ? 0 : 5,
                                  interactive: !reduceMotion && !model.scrolling) {
            ZStack {
                Lens.MeshArt(palette: tone)
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .overlay {
                LinearGradient(colors: [.clear, .clear, .black.opacity(0.62)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.folder?.lastPathComponent ?? "")
                        .font(.display(58, weight: .bold))
                        .tracking(-2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if let range = dateRange {
                        Text(range)
                            .font(.rounded(14, weight: .semibold))
                            .opacity(0.8)
                    }
                }
                .foregroundStyle(.white)
                .padding(28)
            }
            .overlay(alignment: .topLeading) {
                Text(model.recursive ? "DIRECTORY + SUBDIRECTORIES" : "DIRECTORY")
                    .font(.rounded(10.5, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .glassSurface(Capsule(), frost: LensTheme.frostOnPhoto)
                    .environment(\.colorScheme, .dark)
                    .padding(20)
            }
        }
        .id(coverEpoch)
        .frame(width: size.width, height: size.height)
        // Where the pointer rests after scrolling may be the cover: the gallery looks here.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(GalleryGeometry.space)) } action: { model.coverFrame = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        .onTapGesture { if let item { model.activate(item) } }
        // The cover lights the backdrop as a tile does (and holds mid-scroll), with no preview.
        .onHover { inside in
            pointerInside = inside
            if let item { model.hoverCover(item, inside: inside) }
        }
        .onChange(of: model.scrolling) { _, moving in
            if moving { insideAtScroll = pointerInside } else if insideAtScroll, !pointerInside { coverEpoch &+= 1 }
        }
        .task(id: item.map { ThumbnailKey($0) }) {
            guard let item, let thumbnail = await model.thumbnail(item) else { image = nil; return }
            palettes?.remember(thumbnail, for: item)
            withAnimation(.easeOut(duration: 0.35)) { image = thumbnail.image }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.folder.map { "\($0.lastPathComponent), cover photo" } ?? "Cover photo")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let item { model.activate(item) } }
    }

    // MARK: Stats

    private var stats: some View {
        let days = model.days
        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 0) {
                stat(model.count(.photos), "Photos", first: true)
                Rectangle().fill(LensTheme.hairline).frame(width: 0.5, height: 48)
                stat(model.count(.videos), "Videos")
                Rectangle().fill(LensTheme.hairline).frame(width: 0.5, height: 48)
                stat(days.count, "Days")
            }

            VStack(alignment: .leading, spacing: 8) {
                if !summary.isEmpty {
                    Text(summary)
                        .font(.display(18, weight: .regular))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let folder = model.folder {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([folder]) } label: {
                        Label(folder.path(percentEncoded: false).abbreviatingHome, systemImage: "folder")
                            .font(.rounded(13, weight: .semibold))
                            .foregroundStyle(.tint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.plain)
                    .help("Show in Finder")
                }
            }

            HStack(spacing: 8) {
                Lens.PillButton(title: "Subdirectories", symbol: model.recursive ? "checkmark" : "folder.badge.plus") {
                    model.toggleSubfolders()
                }
                .help(model.recursive ? "Showing what's in subdirectories too" : "Include what's in subdirectories")
                .accessibilityLabel("Include Subdirectories")
                .accessibilityValue(model.recursive ? "On" : "Off")
                Spacer(minLength: 8)
                Lens.PillButton(title: "Slideshow", symbol: "play.fill", prominent: true) { model.startSlideshow() }
                    .disabled(model.slides().isEmpty)
                    .help("Slideshow  ⇧⌘F")
            }

            if !days.isEmpty {
                Rectangle().fill(LensTheme.hairline).frame(height: 0.5)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        let months = Set(days.map { $0.prefix(7) }).count > 1
                        // Always capture days, whatever the order: each plays that day here.
                        ForEach(days, id: \.self) { day in
                            StoryBubble.day(model, day, size: 48, withMonth: months)
                        }
                    }
                    // Room for a ring growing under the pointer.
                    .padding(.vertical, 4)
                }
                // The rings scroll inside the panel out to its glass edges and fade there; at
                // either end of the row, the first and last line up with the text above.
                .contentMargins(.leading, Self.leading, for: .scrollContent)
                .contentMargins(.trailing, Self.inset, for: .scrollContent)
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: Self.leading)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: Self.inset)
                    }
                }
                .padding(.leading, -Self.leading)
                .padding(.trailing, -Self.inset)
            }
        }
        .padding(Self.inset)
        .padding(.leading, Self.leading - Self.inset)
        .glassSurface(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    /// The panel's inset from its glass edge, and on the leading side, where the cover card
    /// overlaps it, the inset with that overlap cleared.
    private static let inset: CGFloat = 28
    private static let leading: CGFloat = 64

    private func stat(_ value: Int, _ label: String, first: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted(.number.notation(.compactName)))
                .font(.display(40, weight: .light))
                .tracking(-1)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
            Text(label.uppercased())
                .font(.rounded(10, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, first ? 0 : 18)
        .accessibilityElement(children: .combine)
    }

    /// The folder's dated days run from the first to the last (`days` is sorted).
    private var dateRange: String? {
        let days = model.days
        guard let first = days.first, let last = days.last else { return nil }
        return Copy.range(first, last)
    }

    /// What the folder holds, in a sentence, with anything that needs saying.
    private var summary: String {
        // Only what needs saying: items that won't open, directories skipped, a read under way.
        var parts: [String] = []
        let failed = model.unreadableCount
        if failed > 0 { parts.append("\(failed.formatted()) can't be opened.") }
        let skipped = model.skippedFolders
        if skipped > 0 { parts.append(skipped == 1 ? "1 directory was skipped." : "\(skipped.formatted()) directories were skipped.") }
        if model.loading { parts.append("Still reading…") }
        return parts.joined(separator: " ")
    }
}

extension String {
    var abbreviatingHome: String {
        // The person's home: sandboxed, FileManager's is the app's container.
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
            ?? FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        return abbreviating(home: home)
    }

    /// The path with `home` (with or without its trailing slash) written as "~".
    func abbreviating(home: String) -> String {
        let root = home.hasSuffix("/") ? String(home.dropLast()) : home
        if self == root || self == root + "/" { return "~" }
        return hasPrefix(root + "/") ? "~" + dropFirst(root.count) : self
    }
}
