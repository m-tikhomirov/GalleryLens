import AppKit
import MediaIndex

/// A short, ordered window onto the active filter (or current slideshow day).
/// Only the focused item owns playback. Its neighbors use thumbnails or preloaded stills.
struct MediaCarousel {
    struct Entry: Identifiable {
        let item: MediaItem
        let offset: Int
        var id: String { item.id }
    }

    let items: [MediaItem]
    let index: Int
    init(_ items: [MediaItem], selectedID: String?) {
        self.items = items
        index = items.firstIndex { $0.id == selectedID } ?? 0
    }

    func item(at offset: Int) -> MediaItem? {
        guard !items.isEmpty else { return nil }
        return items[(index + items.count + offset % items.count) % items.count]
    }

    var entries: [Entry] {
        let slots = items.count > 2 ? [-1, 0, 1] : items.indices.map { $0 - index }
        return slots.compactMap { offset in item(at: offset).map { Entry(item: $0, offset: offset) } }
    }
}

extension ViewerModel {
    /// What the deck walks: the section in its order, or a show's slides (a day, a group's
    /// members, the section), re-sorted whenever the order changes.
    var stageItems: [MediaItem] {
        guard let show = slideshow else { return filtered }
        let list = slides(day: show.day, scope: show.scope)
        guard let members = show.members else { return list }
        return list.filter { members.contains($0.id) }
    }
    var carousel: MediaCarousel { MediaCarousel(stageItems, selectedID: selectedID) }
    var position: Int { carousel.index }
    var canZoom: Bool {
        guard slideshow == nil, onStage, let selected, !failed(selected) else { return false }
        return selected.kind == .still || selected.kind == .live
    }
    var canPlay: Bool {
        guard onStage, let selected, !failed(selected), !zoom.active else { return false }
        return selected.kind == .video || selected.kind == .live || selected.kind == .audio
    }

    func show(_ item: MediaItem, movingBy delta: Int? = nil) {
        preview.stop(owner: self)
        let moving = onStage && !fullScreen && selectedID != item.id
        if let delta { direction = delta < 0 ? -1 : 1 }
        else { direction = (stageItems.firstIndex { $0.id == item.id } ?? 0) < position ? -1 : 1 }
        hoveredID = nil
        select(item)
        if !onStage { stageOrigin = item.id }
        onStage = true
        syncStage(reset: true, moving: moving)
        slideshow?.configure()
    }

    func step(_ amount: Int) {
        // An item still opening (its section sorting) takes the steps once it's open.
        if opening != nil {
            noteOpeningSteps(amount)
            return
        }
        guard onStage, !zoom.active, !shortcuts, amount != 0 else { return }
        if let slideshow {
            slideshow.advance(amount)
            slideshow.reveal()
        } else if let item = carousel.item(at: amount), item.id != selectedID {
            show(item, movingBy: amount)
        }
    }

    func syncStage(reset: Bool, moving: Bool = false) {
        guard onStage, let selected else { return }
        if reset {
            zoom.fit()
            zoom.pixels = CGSize(width: selected.metadata.width, height: selected.metadata.height)
            zoom.backing = window?.backingScaleFactor ?? 2
        }
        if failed(selected) { playback.stop(moving: moving) }
        else { playback.present(selected, muted: !preferences.sound, moving: moving) }
        loadPhotos()
    }

    func loadPhotos() {
        guard onStage else { return }
        let hasViewport = zoom.card.width > 0 && zoom.card.height > 0
        guard hasViewport || window == nil else { return }
        let box = hasViewport ? CGSize(width: zoom.card.width * zoom.backing, height: zoom.card.height * zoom.backing)
                              : CGSize(width: 2200, height: 1400)
        let display = window?.screen ?? NSScreen.main
        let hdr = preferences.hdr && (display?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
        deck.load(carousel, box: box,
                  hdr: hdr, zoomed: zoom.active)
    }

    func viewport(card: CGSize, canvas: CGSize, backing: CGFloat) {
        guard card != zoom.card || canvas != zoom.canvas || backing != zoom.backing else { return }
        zoom.card = card
        zoom.canvas = canvas
        zoom.backing = backing
        zoom.pan(to: zoom.offset)
        loadPhotos()
    }

    func setZoom(_ ratio: CGFloat, anchor: CGPoint = .zero, actual: Bool = false) {
        guard canZoom else { return }
        playback.stopLive()
        zoom.set(ratio, anchor: anchor, actual: actual)
        loadPhotos()
    }

    func zoomBy(_ factor: CGFloat) { setZoom(zoom.scale * factor) }
    func actualSize(at point: CGPoint = .zero) { setZoom(1, anchor: point, actual: true) }
    func fit() { zoom.fit(); loadPhotos() }

    func closeStage() {
        guard onStage else { return }
        leaveFullScreen()
        slideshow?.stop()
        slideshow = nil
        playback.ended = nil
        zoom = ZoomState()
        swipe = NavigationSwipe()
        onStage = false
        playback.stop()
        deck.clear()
    }

    func finishDrag(_ translation: CGSize) {
        guard abs(translation.width) >= 46, abs(translation.width) > abs(translation.height) * 1.2 else { return }
        step(translation.width < 0 ? 1 : -1)
    }
}
