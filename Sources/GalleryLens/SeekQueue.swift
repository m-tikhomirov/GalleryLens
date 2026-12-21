import SwiftUI

/// Which of the gallery's scroll requests still counts. Every new destination, and the user's
/// own scrolling, voids all older ones: a seek parked until its group is laid out, one waiting
/// behind a glide, and any jump's landing check. A glide is never cut into (a scroll animation
/// that is can carry the view off afterwards); what comes in meanwhile waits, latest only.
@MainActor final class SeekQueue {
    struct Seek: Equatable {
        let id: String
        let anchor: UnitPoint?
        let animated: Bool
        let request: Int
    }

    private(set) var request = 0
    private(set) var gliding = false
    private(set) var waiting: Seek?
    private(set) var parked: Seek?
    private var glide = 0
    #if DEBUG
    /// The latest few decisions, each stamped with its millisecond (mod 1,000 s), for the
    /// harness to show when a seek misses: a gap between them is the main thread held up.
    private(set) var log = [String]()
    func note(_ line: @autoclosure () -> String) {
        guard Launch.snapshots != nil else { return }
        log.append("\(Int(Date().timeIntervalSinceReferenceDate * 1000) % 1_000_000) " + line())
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
    #endif

    /// A new destination.
    func ask(_ id: String, anchor: UnitPoint?, animated: Bool) -> Seek {
        request &+= 1
        waiting = nil
        parked = nil
        return Seek(id: id, anchor: anchor, animated: animated, request: request)
    }

    func isCurrent(_ request: Int) -> Bool { request == self.request }

    /// Whether a seek may move the view now. A stale one never does; one that comes while a
    /// glide runs waits for it.
    func admit(_ seek: Seek) -> Bool {
        guard isCurrent(seek.request) else { return false }
        if gliding {
            waiting = seek
            return false
        }
        return true
    }

    /// Its group isn't laid out yet.
    func park(_ seek: Seek) {
        if isCurrent(seek.request) { parked = seek }
    }

    /// The parked seek, if it still counts; taking it clears it.
    func unpark() -> Seek? {
        defer { parked = nil }
        return parked.flatMap { isCurrent($0.request) ? $0 : nil }
    }

    func startGlide() -> Int {
        glide &+= 1
        gliding = true
        return glide
    }

    /// The glide is over: what waited for it, if that still counts. A glide the user cut short
    /// has already been let go.
    func endGlide(_ id: Int) -> Seek? {
        guard gliding, glide == id else { return nil }
        gliding = false
        defer { waiting = nil }
        return waiting.flatMap { isCurrent($0.request) ? $0 : nil }
    }

    /// The user scrolled: nothing asked for before stands.
    func userTookOver() {
        request &+= 1
        gliding = false
        waiting = nil
        parked = nil
    }
}
