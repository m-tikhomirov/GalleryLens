import LensKit
import MediaIndex
import SwiftUI

/// Where and when, with what, and the file itself, on a glass side panel: a header, the
/// details in between, and the things you can do along the bottom. It tucks under the
/// photo's edge, so its content starts past the overlap.
struct InfoPanel: View {
    let model: ViewerModel
    let item: MediaItem
    var maxHeight: CGFloat = .infinity

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(20)
            Rectangle().fill(LensTheme.hairline).frame(height: 0.5)
            ViewThatFits(in: .vertical) {
                details
                ScrollView { details }.scrollIndicators(.hidden)
            }
            Rectangle().fill(LensTheme.hairline).frame(height: 0.5)
            actions
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .padding(.leading, DeckLayout.overlap - 12)
        .frame(maxHeight: maxHeight)
        .glassSurface(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private var header: some View {
        let m = item.metadata
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 36, height: 36)
                .background(Circle().fill(LensTheme.selection))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(Copy.kind(item)).font(.rounded(13.5, weight: .semibold))
                    if m.hdr { tag("HDR") }
                    if m.depth { tag("Depth") }
                }
                Text(item.name)
                    .font(.rounded(11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Lens.IconButton(symbol: "xmark", size: 26, help: "Hide Info  I") { model.preferences.info = false }
                .accessibilityLabel("Hide Info")
        }
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        let m = item.metadata
        return VStack(alignment: .leading, spacing: 16) {
            captured(m)
            place(m)
            camera(m)
            file(m)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// When it was taken: the day, the time and its zone's offset, and whether that came from the
    /// file's own date.
    @ViewBuilder
    private func captured(_ m: Metadata) -> some View {
        if let capture = m.capture {
            VStack(alignment: .leading, spacing: 3) {
                Text(capture.date.formatted(Date.FormatStyle(timeZone: capture.zone).weekday(.wide).day().month(.wide).year()))
                    .font(.display(22, weight: .semibold))
                    .tracking(-0.4)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(Copy.time(capture)) · \(Copy.offset(capture))")
                    .font(.rounded(12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if capture.source == .creation || capture.source == .modification {
                    Text("From the file's date")
                        .font(.rounded(11.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Where it was taken, with a way to Maps.
    @ViewBuilder
    private func place(_ m: Metadata) -> some View {
        if let coordinates = m.coordinates {
            HStack(spacing: 10) {
                Label(Copy.coordinates(coordinates), systemImage: "location.fill")
                    .font(.rounded(12, weight: .semibold))
                    .foregroundStyle(.tint)
                    .monospacedDigit()
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Lens.PillButton(title: "Maps", symbol: "map", small: true) { model.maps(item) }
                    .help("Show in Maps")
            }
        }
    }

    /// The camera and lens, and the exposure settings as chips.
    @ViewBuilder
    private func camera(_ m: Metadata) -> some View {
        if m.camera != nil || m.lens != nil || m.aperture != nil || m.exposure != nil || m.iso != nil {
            VStack(alignment: .leading, spacing: 8) {
                Lens.SectionLabel(text: "Camera")
                VStack(alignment: .leading, spacing: 3) {
                    if let camera = m.camera {
                        Text(camera).font(.rounded(13.5, weight: .semibold))
                    }
                    if let lens = m.lens {
                        Text(lens)
                            .font(.rounded(11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                let settings = [m.aperture.map(Copy.aperture), m.exposure.map(Copy.shutter), m.iso.map(Copy.iso)].compactMap { $0 }
                if !settings.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(settings, id: \.self) { chip($0) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// What the file is: by kind, then its folder, name, motion clip and size on disk.
    @ViewBuilder
    private func file(_ m: Metadata) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Lens.SectionLabel(text: "File")
            VStack(alignment: .leading, spacing: 6) {
                switch item.kind {
                case .audio:
                    if let title = m.title { row("Title", title) }
                    if let artist = m.artist { row("Artist", artist) }
                    if let album = m.album { row("Album", album) }
                    if let duration = m.duration { row("Length", Copy.duration(duration)) }
                case .document:
                    row("Kind", Copy.kind(item))
                    if let pages = m.pages { row("Pages", pages.formatted()) }
                    if let title = m.title { row("Title", title) }
                    if let author = m.author { row("Author", author) }
                case .other:
                    row("Kind", Copy.kind(item))
                case .still, .live, .video:
                    row("Size", Copy.pixels(m))
                    if let duration = item.length {
                        row("Length", Copy.duration(duration))
                    }
                }
                if model.recursive, !item.subfolder.isEmpty { row("Directory", item.subfolder) }
                row("Name", item.name)
                if let motion = item.motion { row("Motion", motion.url.lastPathComponent) }
                row("On disk", item.primary.stamp.sizeKnown ? Copy.bytes(item.size) : "Unknown")
            }
        }
    }

    /// The action row: quiet icons on the glass, nothing that writes to the folder.
    private var actions: some View {
        HStack(spacing: 4) {
            Lens.IconButton(symbol: "folder", size: 34, help: "Show in Finder") { model.reveal(item) }
                .accessibilityLabel("Show in Finder")
            Lens.IconButton(symbol: "square.and.arrow.up", size: 34, help: "Share…") { model.share(item) }
                .accessibilityLabel("Share")
            Lens.IconButton(symbol: "doc.on.doc", size: 34, help: "Copy") { model.copyFiles(item) }
                .accessibilityLabel("Copy")
            Spacer(minLength: 8)
            Lens.PillButton(title: "Open With…", small: true) { model.openWith(item) }
        }
    }

    private var symbol: String {
        switch item.kind {
        case .live: "livephoto"
        case .video: "video"
        case .still: "photo"
        case .audio: "music.note"
        case .document: "doc.text"
        case .other: "doc"
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.rounded(11.5))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.rounded(12.5, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.rounded(11.5, weight: .semibold))
            .monospacedDigit()
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(LensTheme.selection))
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.rounded(9.5, weight: .bold))
            .tracking(0.8)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .overlay(Capsule().strokeBorder(LensTheme.ink.opacity(0.35), lineWidth: 1))
            .foregroundStyle(.secondary)
    }
}
