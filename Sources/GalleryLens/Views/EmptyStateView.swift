import LensKit
import MediaIndex
import SwiftUI

/// Everything the window shows before there are photographs: a
/// card in a mesh of colour with the name across it, and a glass panel beside it with what to do:
/// open a folder or a recent one, why a folder can't be read or has gone, the brief read, and an
/// empty folder.
struct EmptyStateView: View {
    let model: ViewerModel
    let dropping: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let roomy = geo.size.width >= 1000
            let card = roomy ? CGSize(width: 360, height: 450) : CGSize(width: 300, height: 375)
            HStack(alignment: .center, spacing: -48) {
                cover(card)
                panel
                    .frame(width: roomy ? 460 : 420)
                    .zIndex(1)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func cover(_ size: CGSize) -> some View {
        let content = Wording(model: model)
        let tone = Palette.placeholder(for: model.folder?.path ?? "GalleryLens")
        // The logo, unless something went wrong: waiting for a directory, reading one, or one empty.
        let calm = model.error == nil
        return Lens.FloatingCard(cornerRadius: 36, glow: calm ? Color(hex: 0x7C6CF6) : tone.glow, tilt: reduceMotion ? 0 : 5,
                                 interactive: !reduceMotion) {
            Group {
                if calm { LogoBackdrop(columns: 5, softness: 0.022) } else { Lens.MeshArt(palette: tone) }
            }
                .frame(width: size.width, height: size.height)
                .overlay {
                    // The app's lens over a gallery; what went wrong, or a drop, as a symbol.
                    if calm && !dropping {
                        LensEmblem {
                            ZStack {
                                Color(hex: 0x14172B)
                                GalleryMosaic(columns: 4)
                                    .scaleEffect(1.2)
                            }
                        }
                        .frame(width: size.width * 0.62, height: size.width * 0.62)
                        .offset(y: -size.height * 0.1)
                        .transition(.opacity)
                    } else {
                        Image(systemName: dropping ? "arrow.down.circle" : content.symbol)
                            .font(.system(size: 64, weight: .ultraLight))
                            .symbolRenderingMode(.hierarchical)
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(.white)
                            .offset(y: -40)
                    }
                }
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.folder?.lastPathComponent ?? "GalleryLens")
                            .font(.display(44, weight: .bold))
                            .tracking(-1.5)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                        Text(model.folder == nil ? "Photos, Live Photos and videos, by the day" : "Directory")
                            .font(.rounded(13, weight: .semibold))
                            .opacity(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(28)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .strokeBorder(Color.white.opacity(dropping ? 0.9 : 0), lineWidth: 3)
                }
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(dropping && !reduceMotion ? 1.03 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dropping)
        .accessibilityHidden(true)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.loading {
                reading
            } else {
                choices
            }
        }
        .padding(30)
        .padding(.leading, 36)
        .glassSurface(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    private var reading: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(model.folder.map { "Reading “\($0.lastPathComponent)”…" } ?? "Reading…")
                .font(.rounded(14, weight: .medium))
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var choices: some View {
        let content = Wording(model: model)
        return VStack(alignment: .leading, spacing: 0) {
            Text(content.title)
                .font(.display(30, weight: .bold))
                .tracking(-0.9)
                .fixedSize(horizontal: false, vertical: true)
            Text(content.message)
                .font(.display(16, weight: .regular))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            HStack(spacing: 8) {
                // Sandboxed, no privacy setting grants a folder: choosing it does.
                if model.error == .denied && !FolderAccess.sandboxed {
                    Lens.PillButton(title: "Privacy & Security", symbol: "hand.raised") { model.openPrivacy() }
                }
                Spacer(minLength: 0)
                Lens.PillButton(title: "Open Directory…", symbol: "folder", prominent: model.error != .denied || FolderAccess.sandboxed) { model.openFolder() }
                    .help("Open Directory…  ⌘O")
            }
            .padding(.top, 22)

            let recents = model.preferences.recents.prefix(5)
            if model.folder == nil, !recents.isEmpty {
                Rectangle().fill(LensTheme.hairline).frame(height: 0.5)
                    .padding(.top, 24)
                Lens.SectionLabel(text: "Recent")
                    .padding(.top, 18)
                    .padding(.bottom, 6)
                VStack(spacing: 2) {
                    ForEach(Array(recents), id: \.self) { url in
                        RecentRow(model: model, url: url) { model.open(url) }
                    }
                }
                .padding(.horizontal, -10)
            }
        }
    }

    /// Words for each way the window can be empty.
    private struct Wording {
        let symbol: String, title: String, message: String

        @MainActor init(model: ViewerModel) {
            switch model.error {
            case .denied:
                (symbol, title, message) = ("lock", "GalleryLens can't read this directory", FolderAccess.sandboxed
                    ? "Choose this directory once to let GalleryLens read it. GalleryLens will remember it while it's in Open Recent."
                    : "Allow access under Privacy & Security → Files and Folders, then open the directory again.")
            case .missing:
                (symbol, title, message) = ("questionmark.folder", "This directory is no longer there",
                    "It may have been moved, renamed or deleted.")
            case .notFolder:
                (symbol, title, message) = ("doc", "That isn't a directory",
                    "Open a directory of photos and videos.")
            case .unreadable:
                (symbol, title, message) = ("exclamationmark.triangle", "This directory can't be read",
                    "Something went wrong while reading it. Try opening it again.")
            case nil where model.folder != nil:
                (symbol, title, message) = ("photo.on.rectangle", "No photos or videos yet",
                    "GalleryLens is watching this directory. Anything you add appears here.")
            case nil:
                (symbol, title, message) = ("photo.on.rectangle.angled", "Open a directory",
                    "Drop a directory of photos and videos here, or press ⌘O.")
            }
        }
    }
}

private struct RecentRow: View {
    let model: ViewerModel
    let url: URL
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                FolderAvatar(model: model, url: url, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(url.lastPathComponent)
                        .font(.rounded(13, weight: .semibold))
                    Text(url.deletingLastPathComponent().path(percentEncoded: false).abbreviatingHome)
                        .font(.rounded(11))
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovering ? LensTheme.selection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(url.path(percentEncoded: false))
    }
}
