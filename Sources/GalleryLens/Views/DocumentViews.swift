import AVFoundation
import LensKit
import MediaIndex
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// Which documents get a live Quick Look preview. A thumbnail is no proof that a preview
/// exists, and `QLPreviewView` reports no failure, so only types macOS previews itself qualify,
/// and only once their content thumbnail has come back.
enum PreviewPolicy {
    static let live: [UTType] = [
        .pdf, .plainText, .rtf, .rtfd, .flatRTFD, .sourceCode, .commaSeparatedText, .usdz, .font,
    ] + Classifier.iWorkTypes + Classifier.officeTypes

    static func showsLive(_ item: MediaItem, representation: Thumbnail.Representation?) -> Bool {
        guard item.kind == .document, representation == .content,
              let type = Classifier.contentType(item.url, isPackage: item.primary.stamp.isPackage) else { return false }
        return live.contains { type.conforms(to: $0) }
    }

    /// "PDF · 12 pages", "Pages", "TXT": what sits on a document's chip.
    static func chip(_ item: MediaItem) -> String {
        let ext = item.url.pathExtension.uppercased()
        let name = item.metadata.kindName.map { $0.replacingOccurrences(of: " document", with: "") } ?? ext
        let short = ext.count <= 4 && !ext.isEmpty ? ext : name
        guard let pages = item.metadata.pages else { return short }
        return "\(short) · \(pages == 1 ? "1 page" : "\(pages) pages")"
    }
}

/// Quick Look's own preview, inside a card. It is live: PDFs scroll and zoom, text selects,
/// sheets switch. The model keeps it, so pointer and key events can be routed to it.
struct DocumentPreviewHost: NSViewRepresentable {
    let model: ViewerModel
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.shouldCloseWithWindow = false
        view.autostarts = true
        view.previewItem = url as NSURL
        model.previewView = view
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url { view.previewItem = url as NSURL }
        model.previewView = view
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        coordinator.model?.previewGone(view)
        view.close()
    }

    final class Coordinator {
        weak var model: ViewerModel?
        init(model: ViewerModel) { self.model = model }
    }
}

/// A document as a page on a soft paper mat: white in daylight, lifted graphite in the dark.
/// The page sits aspect-fit inside the item's fixed shape, so a mismatch is a margin, never a
/// re-flow. A file with only an icon shows the icon large on a mesh of its colours.
struct DocumentFace: View {
    let item: MediaItem
    let image: CGImage?
    let representation: Thumbnail.Representation?
    let tone: Palette
    /// The window's appearance, passed in: a tile's chips force a dark scheme on its content.
    let dark: Bool
    var compact = false

    var body: some View {
        if representation == .icon || image == nil {
            ZStack {
                Lens.MeshArt(palette: tone)
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: compact ? 64 : 140, maxHeight: compact ? 64 : 140)
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
                }
            }
        } else if let image {
            let page = RoundedRectangle(cornerRadius: 6, style: .continuous)
            ZStack {
                (dark ? Color(white: 0.17) : Color(white: 0.97))
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(page)
                    .overlay(page.strokeBorder(LensTheme.hairline, lineWidth: 1))
                    .shadow(color: .black.opacity(dark ? 0.4 : 0.12), radius: 6, y: 3)
                    .padding(compact ? 10 : 18)
            }
        }
    }
}

/// A song's face: its artwork, or a mesh in its colours with a note. Quick Look hands back a
/// generic picture for a song without artwork, so the file's own artwork flag decides.
struct MusicFace: View {
    let image: CGImage?
    let representation: Thumbnail.Representation?
    let artwork: Bool
    let tone: Palette

    var body: some View {
        ZStack {
            Lens.MeshArt(palette: tone)
            if let image, artwork, representation == .content {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

/// The audio disc: the artwork on a black record, turning while it plays.
struct AudioDisc: View {
    let image: CGImage?
    let tone: Palette
    let spinning: Bool
    var size: CGFloat = 28

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !spinning)) { context in
            let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 8) / 8 * 360
            ZStack {
                Lens.MeshArt(palette: tone)
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .padding(size * 0.28)
            .background(Circle().fill(Color.black.opacity(0.85)))
            .overlay(Circle().strokeBorder(tone.ring, lineWidth: 1.5))
            .rotationEffect(.degrees(spinning ? angle : 0))
        }
        .accessibilityHidden(true)
    }
}

/// The song playing, on glass: title, artist and album, a scrubber with the time gone
/// and to go, and the disc turning while it plays.
struct MusicPanel: View {
    let model: ViewerModel
    let item: MediaItem
    let image: CGImage?
    let tone: Palette
    @State private var scrubbing: Double?

    var body: some View {
        let m = item.metadata
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let player = model.playback.item?.id == item.id ? model.playback.player : nil
            let total = player?.currentItem?.duration.seconds ?? m.duration ?? 0
            let now = scrubbing ?? player?.currentTime().seconds ?? 0
            let playing = player?.timeControlStatus == .playing
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AudioDisc(image: image, tone: tone, spinning: playing, size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title ?? item.url.deletingPathExtension().lastPathComponent)
                            .font(.display(22, weight: .semibold))
                            .tracking(-0.3)
                            .lineLimit(2)
                        let byline = [m.artist, m.album].compactMap { $0 }.joined(separator: " · ")
                        if !byline.isEmpty {
                            Text(byline)
                                .font(.rounded(12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if total.isFinite, total > 0 {
                    Slider(value: Binding(get: { min(now, total) }, set: { scrubbing = $0 }), in: 0...total) { editing in
                        if !editing, let target = scrubbing {
                            player?.seek(to: CMTime(seconds: target, preferredTimescale: 600))
                            scrubbing = nil
                        }
                    }
                    .controlSize(.small)
                    .tint(.primary)
                    .accessibilityLabel("Position")
                    HStack {
                        Text(Copy.duration(now))
                        Spacer()
                        Text("−" + Copy.duration(max(0, total - now)))
                    }
                    .font(.rounded(11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .glassSurface(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }
}

/// A file nothing can preview: its type's icon on a mesh, its name and kind, and Open With.
struct FileFace: View {
    let model: ViewerModel
    let item: MediaItem
    let image: CGImage?
    let tone: Palette
    let isFront: Bool

    var body: some View {
        ZStack {
            Lens.MeshArt(palette: tone)
            VStack(spacing: 14) {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(width: isFront ? 120 : 64, height: isFront ? 120 : 64)
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
                } else {
                    Image(systemName: "doc")
                        .font(.system(size: isFront ? 46 : 32, weight: .light))
                }
                if isFront {
                    VStack(spacing: 3) {
                        Text(item.name)
                            .font(.rounded(15, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(Copy.kind(item))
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
