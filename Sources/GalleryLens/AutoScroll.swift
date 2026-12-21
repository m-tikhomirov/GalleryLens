import AppKit
import QuartzCore

/// Middle-click scrolling, as browsers have it. The press marks a still point; from there the
/// view scrolls toward the pointer, faster the farther the pointer is from it. Each frame moves
/// the clip view the way a trackpad does, so the gallery sees ordinary scrolling.
@MainActor final class AutoScroll: NSObject {
    private weak var scrollView: NSScrollView?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    /// The still point: where the press was, in screen coordinates (from the bottom).
    private var origin = CGPoint.zero
    /// When the press was, as events tell time (seconds since the Mac started).
    private var pressed: TimeInterval = 0
    private var wandered = false
    private var resigning: NSObjectProtocol?
    /// It can't go on once its window loses the keyboard (another window or app clicked, whose
    /// clicks never reach the gallery): the gallery ends it.
    var lost: (() -> Void)?
    /// Where the pointer is on screen (from the bottom); the harness puts it where it needs.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// Whether it shows its cursor: the harness, scrolling out of sight, leaves the person's alone.
    var showsCursor = true

    var active: Bool { link != nil }

    /// Up or down, the pointer's distance from the still point: nothing within `still` of it,
    /// then points a second growing with the distance, up to `fastest`.
    nonisolated static func speed(distance: CGFloat) -> CGFloat {
        let beyond = abs(distance) - still
        guard beyond > 0 else { return 0 }
        return min(beyond * gain, fastest) * (distance < 0 ? -1 : 1)
    }

    nonisolated static let still: CGFloat = 12
    private nonisolated static let gain: CGFloat = 8
    nonisolated static let fastest: CGFloat = 9_000

    /// Whether letting go of the button ends it: a button held a while, or moved with, is a
    /// drag; one let go at once leaves it running until the next click or key.
    nonisolated static func endsOnRelease(held: Duration, wandered: Bool) -> Bool {
        wandered || held > .milliseconds(350)
    }

    /// Moved with, in any direction, as a click never is.
    private nonisolated static func wanders(from start: CGPoint, to end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) > 6
    }

    /// Whether letting go at `point` (on screen) at `time` ends it. The release itself counts as
    /// a move: a quick drag can end before any frame has seen the pointer away. The hold is the
    /// events' own times apart, not their handling's: a busy main thread can hand a long hold
    /// over as two events back to back.
    func endsOnRelease(at point: CGPoint, when time: TimeInterval) -> Bool {
        Self.endsOnRelease(held: .seconds(time - pressed), wandered: wandered || Self.wanders(from: origin, to: point))
    }

    /// Starts from `press`, the screen point the button went down at, at `time`, as the event
    /// has them: the pointer may have moved on by the time the press is handled.
    func start(in scrollView: NSScrollView, from press: CGPoint, when time: TimeInterval) {
        stop()
        self.scrollView = scrollView
        origin = press
        pressed = time
        wandered = false
        let link = scrollView.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        last = CACurrentMediaTime()
        if let window = scrollView.window {
            resigning = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lost?() }
            }
        }
        if showsCursor { Self.cursor.set() }
    }

    /// Ends it where it is: that place, if it was running.
    @discardableResult func stop() -> CGFloat? {
        guard let link else { return nil }
        link.invalidate()
        self.link = nil
        if let resigning { NotificationCenter.default.removeObserver(resigning) }
        resigning = nil
        if showsCursor { NSCursor.arrow.set() }
        return scrollView?.contentView.bounds.minY
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let scrollView else {
            lost?()
            return
        }
        let dt = min(max(link.timestamp - last, 0), 0.05)
        last = link.timestamp
        // Below the still point (screen y is from the bottom) scrolls down the gallery.
        let here = pointer()
        let distance = origin.y - here.y
        if Self.wanders(from: origin, to: here) { wandered = true }
        // Buttons and tiles set their own cursors as the pointer crosses them.
        if showsCursor { Self.cursor.set() }
        let speed = Self.speed(distance: distance)
        guard speed != 0 else { return }
        let clip = scrollView.contentView
        let proposed = NSRect(origin: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + speed * dt), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// A white disc with up and down chevrons, its middle on the pointer.
    private static let cursor: NSCursor = {
        let size = NSSize(width: 28, height: 28)
        let image = NSImage(size: size, flipped: false) { rect in
            let disc = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            NSColor.white.setFill()
            disc.fill()
            NSColor.black.withAlphaComponent(0.55).setStroke()
            disc.lineWidth = 1.5
            disc.stroke()
            if let symbol = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .bold)) {
                let box = NSRect(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2,
                                 width: symbol.size.width, height: symbol.size.height)
                symbol.draw(in: box)
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()
}
