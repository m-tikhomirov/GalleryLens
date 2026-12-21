import AVFoundation
import LensKit
import MediaIndex
import SwiftUI

/// Pager on the left, close top right, and the dock at the bottom.
struct DeckChrome: View {
    let model: ViewerModel
    let show: Slideshow?
    let full: Bool
    /// A full-screen video's own controls sit along the bottom, so the dock moves to the top.
    let dockOnTop: Bool
    let compact: Bool
    /// The tall pager fits in the gutter beside the card; otherwise it's one line on top.
    let pagerBeside: Bool

    var body: some View {
        ZStack {
            let pager = DeckPager(index: model.position, count: model.carousel.items.count, heading: heading,
                                  compact: compact, inline: !pagerBeside)
            if pagerBeside {
                pager
                    .padding(.leading, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                pager
                    .padding(.top, DeckLayout.pagerBand.lowerBound)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            Group {
                if full {
                    Lens.GlassButton(symbol: "arrow.down.right.and.arrow.up.left", size: 40, help: "Exit Full Screen  Space") {
                        model.leaveFullScreen()
                    }
                    .accessibilityLabel("Exit Full Screen")
                } else {
                    Lens.GlassButton(symbol: "xmark", size: 40, help: show == nil ? "Back to the gallery  esc" : "End slideshow  esc") {
                        if show != nil { model.endSlideshow() } else { model.closeStage() }
                    }
                    .accessibilityLabel(show == nil ? "Back to the gallery" : "End slideshow")
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            ViewerDock(model: model, show: show, full: full, preferences: model.preferences)
                .padding(dockOnTop ? .top : .bottom, dockOnTop ? 22 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: dockOnTop ? .top : .bottom)
        }
    }

    /// The day being played, or the day the item in front was taken.
    private var heading: String? {
        if let day = show?.day { return day == MediaItem.undatedDay ? "Undated" : Copy.heading(day) }
        guard let item = model.selected else { return nil }
        return item.day == MediaItem.undatedDay ? nil : Copy.heading(item.day)
    }
}

/// The pager: a thin numeral, a column of ticks around where you are, and the total.
struct DeckPager: View {
    let index: Int
    let count: Int
    let heading: String?
    let compact: Bool
    /// One line, for the top band: "SAT, 19 DEC  03 of 28".
    var inline = false

    var body: some View {
        if inline { line } else { column }
    }

    private var line: some View {
        HStack(spacing: 10) {
            if let heading {
                Text(heading.uppercased())
                    .font(.rounded(10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(String(format: "%02d", index + 1))
                .font(.display(20, weight: .light))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(index)))
            Text("of \(count.formatted())")
                .font(.rounded(12, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .frame(height: DeckLayout.pagerBand.upperBound - DeckLayout.pagerBand.lowerBound)
        .glassSurface(Capsule())
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(index + 1) of \(count)")
    }

    @ViewBuilder private var column: some View {
        let window = 9
        let lower = max(0, min(index - window / 2, count - window))
        let ticks = lower..<min(count, lower + window)
        VStack(alignment: .leading, spacing: 10) {
            if let heading {
                Text(heading.uppercased())
                    .font(.rounded(10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            // "1000" and up shrink to the column rather than reach past it.
            Text(String(format: "%02d", index + 1))
                .font(.display(compact ? 46 : 64, weight: .ultraLight))
                .tracking(-2)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .contentTransition(.numericText(value: Double(index)))
            if count > 1 {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(ticks, id: \.self) { i in
                        Capsule()
                            .fill(Color.primary.opacity(i == index ? 0.9 : 0.25))
                            .frame(width: i == index ? 26 : 10, height: 3)
                    }
                }
            }
            Text("of \(count.formatted())")
                .font(.rounded(12, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: DeckLayout.pagerColumn - 36, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(index + 1) of \(count)")
    }
}

/// The slideshow's clock, drawn like a story's: one bar per item when they fit, else one bar for
/// the item in front. A video's bar follows the video.
struct StoryBars: View {
    let model: ViewerModel
    let show: Slideshow
    let item: MediaItem

    var body: some View {
        let count = model.carousel.items.count
        let index = model.position
        let segmented = count > 1 && count <= 40
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: show.paused)) { _ in
            let progress = fraction()
            HStack(spacing: 4) {
                ForEach(segmented ? Array(0..<count) : [index], id: \.self) { i in
                    Capsule()
                        .fill(Color.white.opacity(0.3))
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Capsule()
                                    .fill(Color.white)
                                    .frame(width: geo.size.width * (i < index ? 1 : i == index ? progress : 0))
                            }
                        }
                        .frame(height: 2.5)
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The show owns the clock, so these bars can move into or out of full screen without
    /// starting over. A video's bar follows the video.
    private func fraction() -> CGFloat {
        if item.kind == .video, model.playback.item?.id == item.id, let player = model.playback.player,
           let current = player.currentItem {
            let total = current.duration.seconds
            guard total.isFinite, total > 0 else { return 0 }
            let limit = model.preferences.videos == .firstTen ? min(10, total) : total
            return CGFloat(min(1, max(0, player.currentTime().seconds / limit)))
        }
        return CGFloat(show.progress())
    }
}
