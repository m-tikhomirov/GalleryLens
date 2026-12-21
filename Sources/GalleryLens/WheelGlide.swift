import AppKit
import QuartzCore

/// A mouse wheel's steps, eased. SwiftUI's scroll view moves the whole step in one frame (ten
/// points a line), which reads as a stutter where a trackpad glides. Each step here adds to
/// where the view is heading instead, and the clip view follows over a few frames, moved the
/// way a trackpad moves it, so the gallery sees ordinary scrolling. SwiftUI doesn't count that
/// as the user's: told nothing, it would put back its last programmatic place the next time the
/// gallery is laid out anew (an item opening or closing), so it's told where a step comes to rest.
@MainActor final class WheelGlide: NSObject {
    private weak var scrollView: NSScrollView?
    private var target: CGFloat = 0
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    /// A glide asked for later (the last screen of a jump to the top or end). Any stop, or a
    /// newer step or glide, drops it.
    private var pending: Task<Void, Never>?
    /// How fast the view closes on its target, per second: most of a step lands in 0.15 s.
    nonisolated private static let rate = 20.0
    /// Where a step came to rest on its own, for SwiftUI's own scroll position.
    var rested: ((CGFloat) -> Void)?

    /// AppKit's own smooth scrolling setting, on unless turned off.
    static var enabled: Bool { UserDefaults.standard.object(forKey: "NSScrollAnimationEnabled") as? Bool ?? true }

    /// A step of `delta` points (down is positive), from wherever the view is heading now.
    func add(_ delta: CGFloat, to scrollView: NSScrollView) {
        pending?.cancel()
        let base = self.scrollView === scrollView && link != nil ? target : scrollView.contentView.bounds.minY
        glide(to: base + delta, in: scrollView)
    }

    /// Eases the view to `y` (as far as the content goes), from where it is.
    func glide(to y: CGFloat, in scrollView: NSScrollView) {
        pending?.cancel()
        self.scrollView = scrollView
        target = Self.clamped(y, in: scrollView.contentView)
        guard link == nil else { return }
        let link = scrollView.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        last = CACurrentMediaTime()
    }

    /// The same, `delay` from now, unless the glide is stopped or sent elsewhere first.
    func glide(to y: CGFloat, in scrollView: NSScrollView, after delay: Duration) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.glide(to: y, in: scrollView)
        }
    }

    /// Lets go where it is: a seek, a deal, an item opening or the trackpad takes over from
    /// here, and a glide still waiting to start never does. Returns the place if a step was
    /// easing in.
    @discardableResult func stop() -> CGFloat? {
        pending?.cancel()
        pending = nil
        guard let link else { return nil }
        link.invalidate()
        self.link = nil
        return scrollView?.contentView.bounds.minY
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let scrollView else {
            stop()
            return
        }
        let clip = scrollView.contentView
        let dt = min(max(link.timestamp - last, 0), 0.05)
        last = link.timestamp
        // The content can change height under a step (a rescan): never past its new end.
        target = Self.clamped(target, in: clip)
        let y = clip.bounds.minY
        let next = Self.eased(from: y, to: target, dt: dt)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: next))
        scrollView.reflectScrolledClipView(clip)
        if next == target {
            stop()
            rested?(target)
        }
    }

    /// Where the view is a frame of `dt` seconds later, from `y` toward `target`: a share of the
    /// way at `rate`, and onto the target itself once within half a point.
    nonisolated static func eased(from y: CGFloat, to target: CGFloat, dt: CFTimeInterval) -> CGFloat {
        abs(target - y) < 0.5 ? target : y + (target - y) * (1 - exp(-dt * rate))
    }

    private static func clamped(_ y: CGFloat, in clip: NSClipView) -> CGFloat {
        clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size)).minY
    }
}
