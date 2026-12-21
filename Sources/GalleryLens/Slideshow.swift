import AppKit
import AVFoundation
import MediaIndex
import Observation

@Observable @MainActor final class Slideshow {
    typealias Wait = @Sendable (Duration) async throws -> Void
    /// The clock a show keeps; tests hand theirs in.
    fileprivate nonisolated static let realTime: Wait = { try await Task.sleep(for: $0) }
    let day: String?
    /// The section the show was started in. Its slides stay that section's, whatever the
    /// window falls back to showing when a rescan empties it.
    let scope: Filter
    /// A group's show: its members when it started, walked in whatever order is in effect.
    let members: Set<String>?
    private let wait: Wait
    private(set) var paused = false
    private(set) var controls = false
    private(set) var revision = 0
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var deadline: ContinuousClock.Instant?
    @ObservationIgnored private var remaining: Duration?
    /// The still in front's whole time, for its progress bar.
    @ObservationIgnored private var length: Duration?
    @ObservationIgnored weak var model: ViewerModel?

    init(model: ViewerModel, day: String?, scope: Filter, members: Set<String>? = nil,
         wait: @escaping Wait = realTime) {
        self.model = model
        self.day = day
        self.scope = scope
        self.members = members
        self.wait = wait
    }

    func reveal() {
        controls = true
        NSCursor.setHiddenUntilMouseMoves(false)
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            controls = false
            if model?.window?.isKeyWindow == true { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    private func keepAwake(_ enabled: Bool) {
        if enabled && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                            reason: "Playing a slideshow")
        } else if !enabled, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    func configure(resuming: Bool = false) {
        guard let model, let current = model.selected else { return }
        timer?.cancel()
        deadline = nil
        if !resuming { remaining = nil; length = nil; revision &+= 1 }
        keepAwake(!paused)
        if current.kind == .video {
            let limit: CMTime = model.preferences.videos == .firstTen ? CMTime(seconds: 10, preferredTimescale: 600) : .invalid
            model.playback.videoLimit = limit
            model.playback.setVideoPaused(paused)
            return
        }
        guard !paused else { return }
        if current.kind == .live { model.playback.playLive() }
        let duration = remaining ?? .seconds(model.preferences.interval)
        if length == nil { length = duration }
        let turn = revision
        deadline = .now.advanced(by: duration)
        timer = Task { [weak self, wait] in
            do { try await wait(duration) } catch { return }
            guard let self, !Task.isCancelled, turn == revision, !paused else { return }
            advance(1)
        }
    }

    /// How far the still in front is through its time. The show keeps it, not the bars, so
    /// moving the bars (into or out of full screen) never restarts them.
    func progress(at now: ContinuousClock.Instant = .now) -> Double {
        let whole = length ?? .seconds(model?.preferences.interval ?? 5)
        guard whole > .zero else { return 0 }
        let left = if !paused, let deadline { max(.zero, now.duration(to: deadline)) } else { remaining ?? whole }
        return min(1, max(0, 1 - left / whole))
    }

    func toggle() {
        guard let model else { return }
        paused.toggle()
        if paused {
            remaining = deadline.map { max(.milliseconds(1), ContinuousClock.now.duration(to: $0)) }
            timer?.cancel()
            keepAwake(false)
            if model.selected?.kind == .live { model.playback.stopLive() }
            model.playback.setVideoPaused(true)
        } else { configure(resuming: true) }
        reveal()
    }

    func advance(_ delta: Int) {
        guard let model else { return }
        guard let next = model.carousel.item(at: delta) else { model.endSlideshow(); return }
        if model.selected == next { model.playback.stop() }
        model.show(next, movingBy: delta)
    }

    func refresh() {
        guard let model else { return }
        let list = model.stageItems
        // Nothing visual is left: end the show and leave the stage, rather than open what the
        // selection fell to (a song would start playing, a document would open).
        guard let first = list.first else { model.endSlideshow(closing: true); return }
        if let current = model.selected, list.contains(current) {
            if let player = model.playback.player, model.preferences.videos == .firstTen, player.currentTime().seconds >= 10 {
                advance(1)
            } else { configure() }
        } else {
            // A failed or skipped slide has just left the eligible list. Continue in folder order.
            let eligible = Set(list.map(\.id))
            let next = model.filtered.drop(while: { $0.id != model.selectedID }).dropFirst()
                .first(where: { eligible.contains($0.id) })
            model.show(next ?? first, movingBy: 1)
        }
    }

    func stop() {
        timer?.cancel()
        idle?.cancel()
        keepAwake(false)
        NSCursor.setHiddenUntilMouseMoves(false)
        model = nil
    }
}

extension ViewerModel {
    /// A show's slides: visual, readable items of a day or of a section (the one showing, or a
    /// running show's own), in gallery order.
    func slides(day: String? = nil, scope: Filter? = nil) -> [MediaItem] {
        let source = scope.map { scope in scope == filter ? filtered : ordered(scope) } ?? filtered
        let candidates = day.map { day in scope == nil ? byDay[day] ?? [] : source.filter { $0.day == day } } ?? source
        return candidates.filter(slideEligible)
    }

    /// Slideshows are visual and readable: music and documents never join one, nor videos when
    /// the slideshow skips them.
    func slideEligible(_ item: MediaItem) -> Bool {
        Filter.gallery.includes(item) && !failed(item) && (preferences.videos != .skip || item.kind != .video)
    }

    /// A group's slides: its visual, readable items in the order in effect, which may span days.
    func slides(group: String) -> [MediaItem] {
        sections.first { $0.id == group }?.items.filter(slideEligible) ?? []
    }

    /// A show of a group under its header (a day's included): its members are fixed when it
    /// starts, and it starts with the group's first.
    func startSlideshow(group: String, wait: @escaping Slideshow.Wait = Slideshow.realTime) {
        let list = slides(group: group)
        guard let first = list.first else { return }
        startSlideshow(members: Set(list.map(\.id)), from: first.id, wait: wait)
    }

    /// Starts a show of the section showing (or one day of it). The section is taken, and
    /// pinned, when the show is asked for; a start that has to wait a moment keeps to it and is
    /// dropped if a rescan leaves it nothing to show.
    func startSlideshow(day: String? = nil, scope: Filter? = nil, members: Set<String>? = nil, from start: String? = nil,
                        wait: @escaping Slideshow.Wait = Slideshow.realTime) {
        guard slideshow == nil else { return }
        let scope = scope ?? filter
        guard slides(day: day, scope: scope).contains(where: { members?.contains($0.id) ?? true }) else { return }
        // Starting a show by hand pins its section, so it can't change under the show. A
        // delayed start never pins the section the window fell back to meanwhile.
        if scope == filter { pinShowing() }
        // The pin can commit a pending publication at once: the slides are what's left after it,
        // the requested members kept; none left, no show.
        let list = slides(day: day, scope: scope).filter { members?.contains($0.id) ?? true }
        guard let first = list.first else { return }
        // SwiftUI must finish replacing the gallery columns before AppKit can
        // update window chrome. Coalesce commands sent in the same render pass.
        if window != nil, let change = filterChange, change.duration(to: .now) < .milliseconds(100) {
            queuedShow?.cancel()
            queuedShow = Task { [weak self] in
                try? await Task.sleep(until: change.advanced(by: .milliseconds(100)), clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.startSlideshow(day: day, scope: scope, members: members, from: start, wait: wait)
            }
            return
        }
        // Its start, if still there; else a group's first member left, or for the section's own
        // show the selection.
        let item = start.flatMap { id in list.first { $0.id == id } }
            ?? (day == nil && members == nil ? list.first { $0.id == selectedID } ?? first : first)
        shortcuts = false
        let show = Slideshow(model: self, day: day, scope: scope, members: members, wait: wait)
        slideshow = show
        playback.stop()
        playback.ended = { [weak show] in if show?.paused == false { show?.advance(1) } }
        self.show(item)
        show.reveal()
    }

    /// Esc and the last slide come back to the deck on the current item; `closing` leaves the
    /// stage instead.
    func endSlideshow(closing: Bool = false) {
        guard let slideshow else { return }
        slideshow.stop()
        self.slideshow = nil
        playback.ended = nil
        playback.videoLimit = .invalid
        if playback.playingLive { playback.stopLive() }
        if !closing, onStage, let selected, filtered.contains(selected) { syncStage(reset: true) }
        else { closeStage() }
    }
}
