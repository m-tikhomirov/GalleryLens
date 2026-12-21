import LensKit
import MediaIndex
import SwiftUI

extension GallerySection {
    /// "Saturday, 19 October" (with its year unless it's this one), "Added Friday, 18 October",
    /// "A", "PDF", "Over 1 GB", "Day 1".
    var title: String {
        switch group {
        case .day(let day): day == MediaItem.undatedDay ? "Undated" : Copy.day(day)
        case .added(let day, _): "Added \(Copy.day(day))"
        case .letter(let letter): letter
        case .type(let name): name
        case .size(let band): Grouping.sizeBands[band].title
        case .length(let band): Grouping.lengthBands[band].title
        case .folder(let path): path.isEmpty ? "Top level" : (path as NSString).lastPathComponent
        case .leftover(let name): name
        }
    }

    /// The count, then what the order measures: the time span of a day, a band's total size or
    /// length, a folder's path; whether Added had to go by creation dates.
    var subtitle: String {
        var parts = [Copy.items(items.count)]
        switch group {
        case .day(let day):
            // Earliest to latest by each capture's own clock, so a day that crosses offsets
            // still reads in the order the times were seen there.
            if day != MediaItem.undatedDay, let range = localRange {
                let start = Copy.time(range.0), end = Copy.time(range.1)
                parts.append(start == end ? start : "\(start)–\(end)")
            }
        case .added(_, let approximate):
            if approximate { parts.append("by creation date") }
        case .size:
            parts.append(Copy.bytes(items.reduce(0) { $0 + $1.size }))
        case .length:
            parts.append(Copy.duration(items.reduce(0) { $0 + ($1.length ?? 0) }))
        case .folder(let path):
            if path.contains("/") { parts.append(path) }
        case .letter, .type, .leftover:
            break
        }
        return parts.joined(separator: " · ")
    }
}

/// A story ring around a picture: a day in the hero, a group beside its header. Plays its
/// slideshow; dimmed and disabled when there is nothing to play, with help saying why.
struct StoryBubble: View {
    let model: ViewerModel
    let item: MediaItem?
    let tint: String
    let size: CGFloat
    var label: String?
    /// The section's symbol, on a small glass badge, for groups of songs or documents.
    private(set) var badge: String?
    let playable: Bool
    let help: String
    /// Near the screen: only then does it keep a picture (a small one).
    var active = true
    let play: () -> Void
    @State private var image: CGImage?
    @State private var hovering = false
    @Environment(\.palettes) private var palettes

    var body: some View {
        let tone = item.flatMap { palettes?[$0] } ?? Palette.placeholder(for: tint)
        Button(action: play) {
            VStack(spacing: 6) {
                StoryRing(palette: tone, lineWidth: 1.6, turning: hovering) {
                    ZStack {
                        Lens.MeshArt(palette: tone)
                        if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                        Image(systemName: "play.fill")
                            .font(.system(size: size * 0.26))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.3), radius: 3)
                            .opacity(hovering ? 1 : 0)
                    }
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                }
                .overlay(alignment: .bottomTrailing) {
                    if let badge {
                        Image(systemName: badge)
                            .font(.system(size: size * 0.2, weight: .semibold))
                            .frame(width: size * 0.42, height: size * 0.42)
                            .glassSurface(Circle())
                            .offset(x: 3, y: 3)
                    }
                }
                .scaleEffect(hovering ? 1.06 : 1)
                .opacity(playable ? 1 : 0.45)
                if let label {
                    Text(label)
                        .font(.rounded(11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .opacity(playable ? 1 : 0.55)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Lens.PressableStyle())
        .disabled(!playable)
        .onHover { inside in withAnimation(.lift) { hovering = inside && playable } }
        .help(help)
        .accessibilityLabel(help)
        // A ring-sized copy, made only near the screen and let go away from it; a new item's
        // picture replaces the old one's, never shows it meanwhile.
        .task(id: active ? item.map { ThumbnailKey($0) } : nil) {
            image = nil
            guard active, let item, let thumbnail = await model.thumbnail(item, visible: false), !Task.isCancelled else { return }
            palettes?.remember(thumbnail, for: item)
            let fitted = await Self.ringImage(thumbnail, edge: Int(size * 3))
            if !Task.isCancelled { image = fitted }
        }
    }

    @concurrent private static func ringImage(_ thumbnail: Thumbnail, edge: Int) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return Thumbnails.fitted(thumbnail.image, edge: edge)
    }
}

extension StoryBubble {
    /// A capture day in the hero: that day's slides in the section showing, in its order.
    /// A day with none there stays, dimmed: "Nothing from Friday in Videos".
    static func day(_ model: ViewerModel, _ day: String, size: CGFloat, withMonth: Bool) -> StoryBubble {
        // The day's picture comes from the whole folder; whether it plays, from the section.
        let items = model.folderDays[day] ?? []
        let item = items.first { Filter.gallery.includes($0) && $0.kind != .video && !model.failed($0) }
            ?? items.first { Filter.gallery.includes($0) } ?? items.first
        let playable = !model.slides(day: day).isEmpty
        let name = Copy.day(day)
        let weekday = name.split(separator: ",").first.map(String.init) ?? name
        return StoryBubble(model: model, item: item, tint: day, size: size, label: Copy.shortDay(day, withMonth: withMonth),
                           playable: playable,
                           help: playable ? "Slideshow of \(name)" : "Nothing from \(weekday) in \(model.filter.title)") {
            model.startSlideshow(day: day)
        }
    }
}

/// A group's story ring, then its title over its count and measure ("Over 1 GB" over
/// "12 items · 3.4 GB"), set straight on the canvas, with the subfolders a day came from (when
/// they're included) and a slideshow of just that group.
struct GroupHeader: View {
    let model: ViewerModel
    let section: GallerySection
    /// Near the screen: its ring shows a picture.
    var near = true

    var body: some View {
        let title = section.title
        let day = section.day
        // Its own items decide, not a search of the whole gallery: every header asks per render.
        let playable = section.items.contains(where: model.slideEligible)
        // Plays this group, a day's too, with its members fixed as it starts; the hero's rings
        // play days as they are.
        let play = { model.startSlideshow(group: section.id) }
        let visual = section.items.contains { Filter.gallery.includes($0) }
        let badge: String? = visual ? nil : section.items.first?.kind == .audio ? "music.note" : "doc.text"
        HStack(alignment: .center, spacing: 16) {
            StoryBubble(model: model, item: section.ringItem, tint: section.id, size: 44, badge: badge,
                        playable: playable, help: playable ? "Slideshow of \(title)" : "Nothing to play in \(title)",
                        active: near, play: play)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.display(30, weight: .bold))
                    .tracking(-0.9)
                Text(section.subtitle)
                    .font(.rounded(12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if let folders {
                    Label(folders, systemImage: "folder")
                        .font(.rounded(12))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 16)
            Lens.PillButton(title: "Play", symbol: "play.fill", small: true, action: play)
                .disabled(!playable)
                .help(day == nil ? "Slideshow of this group" : "Slideshow of this day")
                .accessibilityLabel("Slideshow of \(title)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Day 1 · Day 2 · Top level", only when subfolders are included and a day or other
    /// group (not a folder's own) spans them.
    private var folders: String? {
        guard model.recursive else { return nil }
        if case .folder = section.group { return nil }
        let names = Set(section.items.map(\.subfolder))
        guard names != [""] else { return nil }
        let sorted = names.sorted { a, b in a.isEmpty != b.isEmpty ? !a.isEmpty : a.localizedStandardCompare(b) == .orderedAscending }
        let shown = sorted.prefix(3).map { $0.isEmpty ? "Top level" : $0 }
        let more = sorted.count - shown.count
        return shown.joined(separator: " · ") + (more > 0 ? " · +\(more) more" : "")
    }
}
