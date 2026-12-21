import LensKit
import MediaIndex
import Observation
import SwiftUI

/// Palettes of the thumbnails this window has shown, so hovering a tile re-lights the canvas
/// at once instead of waiting for another decode. Four colours a photo; no images are kept.
/// Each palette is watched on its own: one arriving redraws only what shows that file, not
/// everything showing any palette (the backdrop, the hero, every header and tile), which a jump
/// landing among fifty new tiles would redraw fifty times.
@MainActor @Observable final class PaletteStore {
    @MainActor @Observable final class Slot {
        var palette: Palette?
    }

    @ObservationIgnored private var slots: [ThumbnailKey: Slot] = [:]
    @ObservationIgnored private let limit: Int
    /// Palettes kept. Only they count towards the limit: the empty slots readers make while they
    /// wait never let the store go by themselves, or their readers, told, would make them again
    /// and the next palette would let it go again. Those go with every purge.
    @ObservationIgnored private var filled = 0
    /// Every reader watches this too: when the slots are let go, each draws again and watches a
    /// slot that's kept, for a palette it was still waiting for as well.
    private var purges = 0

    init(limit: Int = 8_000) { self.limit = limit }

    /// A palette not measured yet is still watched for: it redraws its reader when it comes.
    subscript(_ item: MediaItem) -> Palette? {
        _ = purges
        return slot(ThumbnailKey(item)).palette
    }

    /// Thumbnails arrive in tasks, never while a view is drawn, so the slots are let go (and their
    /// readers told) here rather than when one is read.
    func remember(_ thumbnail: Thumbnail, for item: MediaItem) {
        let key = ThumbnailKey(item)
        guard slots[key]?.palette == nil else { return }
        if filled >= limit {
            slots.removeAll(keepingCapacity: true)
            filled = 0
            purges &+= 1
        }
        slot(key).palette = Palette(thumbnail: thumbnail)
        filled += 1
    }

    private func slot(_ key: ThumbnailKey) -> Slot {
        if let slot = slots[key] { return slot }
        let slot = Slot()
        slots[key] = slot
        return slot
    }
}

extension EnvironmentValues {
    @Entry var palettes: PaletteStore? = nil
}
