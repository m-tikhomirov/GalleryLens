import CoreGraphics

/// The tiles' frames in the gallery's space, and which tile view may report each: the newest
/// view of a tile, in the layout showing.
struct TileFrames {
    private(set) var frames = [String: CGRect]()
    /// Which tile view registered each frame, by the serial number it was made with. When a
    /// regroup moves a tile to another column its new view can appear before the old one goes:
    /// the older view's late reports and its leaving must not touch the newer one's frame.
    private(set) var owners = [String: Int]()
    /// The newest report taken for each tile, by the layout it was made in and the view that
    /// made it, kept after the view lets go: a late report from an older layout, from an older
    /// view, or from a view that has left can't bring back a frame from a layout that's gone.
    private var newestReport = [String: (revision: Int, serial: Int)]()
    /// The newest claim retired for each tile: a view that left never registers again, whatever
    /// layout its late report comes from, and whether or not it ever registered.
    private var retired = [String: Int]()

    /// Takes a tile's frame report, and says whether it was taken: only from the layout showing,
    /// `current` (a late report from an obsolete one never lands, even for a tile not yet
    /// reported anew), and only from the newest view of the tile.
    mutating func register(_ id: String, _ frame: CGRect, serial: Int, revision: Int, current: Int) -> Bool {
        guard revision == current, serial > retired[id] ?? 0 else { return false }
        if let newest = newestReport[id], (revision, serial) < (newest.revision, newest.serial) { return false }
        newestReport[id] = (revision, serial)
        owners[id] = serial
        frames[id] = frame
        return true
    }

    /// A view leaving: its claim is retired (its later reports never count), and its frame let go
    /// if it holds it; false when it doesn't (a newer view does, or it never registered).
    mutating func release(_ id: String, serial: Int) -> Bool {
        retired[id] = max(retired[id] ?? 0, serial)
        guard owners[id] == serial else { return false }
        owners[id] = nil
        frames[id] = nil
        return true
    }

    /// A new layout: the old one's rectangles go with it (↑/↓ falls back to the list until the
    /// new reports, which every tile sends for the new layout); who owns each entry stays, and
    /// so do the newest reports and the retired claims.
    mutating func forgetFrames() {
        frames.removeAll(keepingCapacity: true)
    }
}
