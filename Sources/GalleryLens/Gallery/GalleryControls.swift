import AppKit

/// The gallery showing, as the window's model asks things of it. Set by that gallery when it
/// appears; a gallery fading out after a newer one appeared leaves the newer one in place.
@MainActor protocol GalleryControls: AnyObject {
    /// Scrolls to a tile. Asked as each request is made, never carried by a change SwiftUI
    /// watches: it drops a second change within one slow frame, and with it the last of quick
    /// requests (an arrow key held down).
    func reveal(_ id: String)
    /// Eases a mouse wheel's step of so many lines at a window point; false leaves the event to
    /// whatever is under the pointer.
    func wheelStep(lines: CGFloat, at point: CGPoint) -> Bool
    /// Takes the gallery to its very top, or to its end.
    func jumpToEdge(top: Bool)
    /// Middle-click scrolling's events: true for one it took (the press that starts it, and the
    /// click or Esc that ends it).
    func autoscroll(_ event: NSEvent) -> Bool
    /// What the pointer is over once the gallery is still: a tile, or the folder's cover, which
    /// lights the backdrop as a tile does but never previews. The same item can be both.
    func underPointer() -> (id: String, cover: Bool)?
    /// What's on screen just before the order changes, for the cards to take off from.
    func captureForDeal()
}
