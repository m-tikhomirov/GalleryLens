#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    // GALLERYLENS_WHEEL=1: a mouse wheel's step eases in over several frames and ends where
    // the scroll view's own step would; quick steps add up; the top holds; a seek made
    // mid-step lands; a trackpad's scrolling is left to the scroll view.
    func wheel() async throws -> Never {
        // Easing runs on the display's frames, and a sleeping display has none.
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { print("Wheel check needs the display awake"); exit(21) }
        guard try await ready() else { print("Fixture never ready"); exit(13) }
        try await Task.sleep(for: .seconds(1))
        guard let window = model.window, let content = window.contentView else { exit(14) }
        // The middle of the window, over the gallery.
        let check = WheelCheck(run: self, point: CGPoint(x: content.frame.midX, y: content.frame.midY))
        // In this order: each leaves the gallery where the next one starts.
        try await check.oneStep()
        try await check.quickSteps()
        try await check.holdsAtTheTop()
        try await check.seekMidStep()
        try await check.stepAgainstAGlide()
        try await check.openMidStep()
        try await check.openAfterASeek()
        try await check.hoverMidScroll()
        try await check.middleClick()
        try await check.jumpButtons()
        try await check.endThenOpenAtOnce()
        check.trackpadLeftAlone()
        print("Wheel failures", check.failures)
        exit(check.failures == 0 ? 0 : 9)
    }
}

/// The wheel check's cases, and what they share: the point the steps are taken at and the
/// failures counted so far.
@MainActor private final class WheelCheck {
    let run: HarnessRun
    let point: CGPoint
    var failures = 0
    var model: ViewerModel { run.model }
    var gallery: GalleryScroller? { run.gallery }
    var visibleRect: CGRect { run.visibleRect }

    init(run: HarnessRun, point: CGPoint) {
        self.run = run
        self.point = point
    }

    /// The view's place each time it changes, with its time (ms) from just before the
    /// first step, for `duration`; each step (lines, down negative) is taken at its time.
    private func trail(_ steps: [(at: Int, lines: CGFloat)], for duration: Int) async throws -> [(at: Int, y: CGFloat)] {
        var places = [(at: 0, y: visibleRect.minY)]
        var pending = steps
        let start = Date()
        func elapsed() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        while elapsed() < duration {
            while let step = pending.first, elapsed() >= step.at {
                pending.removeFirst()
                if model.gallery?.wheelStep(lines: step.lines, at: point) != true { print("Wheel step not taken"); failures += 1 }
            }
            try await Task.sleep(for: .milliseconds(4))
            if visibleRect.minY != places.last?.y { places.append((elapsed(), visibleRect.minY)) }
        }
        return places
    }

    /// Eased: still moving 60 ms after the last step, where an unsmoothed wheel moves
    /// once, in the frame the step is taken, whatever the display's frame rate.
    func report(_ label: String, _ places: [(at: Int, y: CGFloat)], moved expected: CGFloat, lastStep: Int) {
        let moved = (places.last?.y ?? 0) - (places.first?.y ?? 0)
        let steady = zip(places, places.dropFirst()).allSatisfy { expected >= 0 ? $1.y >= $0.y : $1.y <= $0.y }
        let settled = places.last?.at ?? 0
        let eased = settled - lastStep >= 60
        print("Wheel", label, "moved", moved, "expected", expected, "in", places.count - 1, "frames, settled",
              settled - lastStep, "ms after the last step", steady ? "steady" : "BACKWARDS", eased ? "eased" : "JUMPED")
        if abs(moved - expected) > 1 || !steady || !eased { failures += 1 }
    }

    /// Opens a readable tile on screen and closes it again: the place the gallery was opened
    /// at, and the place it comes back to. Behind the stage the gallery shifts about 30 pt and
    /// back on its own, to within a few points; a step left running would be 50 or more off.
    /// Nil, said why, when there's no such tile or the item didn't open or close: a check
    /// that saw no visit to the stage proves nothing.
    private func openAndClose() async throws -> (opened: CGFloat, back: CGFloat)? {
        guard let shown = model.filtered.first(where: {
            !model.failed($0) && model.frames[$0.id]?.intersects(visibleRect) == true
        }) else { print("Wheel: NO TILE on screen to open"); return nil }
        model.activate(shown)
        try await Task.sleep(for: .milliseconds(50))
        guard model.onStage else { print("Wheel: the tile DIDN'T OPEN"); return nil }
        let opened = visibleRect.minY
        try await Task.sleep(for: .milliseconds(600))
        model.closeStage()
        try await Task.sleep(for: .milliseconds(700))
        guard !model.onStage else { print("Wheel: the item DIDN'T CLOSE"); return nil }
        return (opened, visibleRect.minY)
    }

    // One step of three lines: thirty points, as the scroll view's ten a line.
    func oneStep() async throws {
        report("one step", try await trail([(0, -3)], for: 500), moved: 30, lastStep: 0)
    }

    // Five quick steps of two lines, 30 ms apart, one glide of a hundred points.
    func quickSteps() async throws {
        report("quick steps", try await trail((0..<5).map { (at: $0 * 30, lines: -2) }, for: 700), moved: 100, lastStep: 120)
    }

    // Far up: it stops at the gallery's top (scrolled to zero, its inset above the
    // grid), never past it, and the next step up moves nothing.
    func holdsAtTheTop() async throws {
        let top = -GalleryGeometry.top
        let up = try await trail([(0, 400)], for: 900).map(\.y)
        let still = try await trail([(0, 5)], for: 300).map(\.y)
        let held = abs((up.last ?? 0) - top) <= 0.5 && up.allSatisfy { $0 >= top - 0.5 }
            && still.allSatisfy { abs($0 - top) <= 0.5 }
        print("Wheel to the top", up.last ?? 0, "of", top, "then", still.last ?? 0, held ? "held" : "MISSED")
        if !held { failures += 1 }
    }

    // A seek made while a long step is easing in lands on its tile.
    func seekMidStep() async throws {
        if let far = model.filtered.dropFirst(model.filtered.count / 2).first {
            _ = try await trail([(0, -40)], for: 40)
            model.select(far, scroll: true)
            try await Task.sleep(for: .milliseconds(1500))
            let landed = model.frames[far.id].map { $0.intersects(visibleRect) } ?? false
            print("Wheel then seek", landed ? "landed" : "MISSED")
            if !landed { failures += 1 }
        }
    }

    // A step against a seek's glide under way wins from where the glide had got to,
    // and nothing carries the view on to the seek's tile afterwards.
    func stepAgainstAGlide() async throws {
        let middle = visibleRect.midY
        if let near = model.filtered.first(where: { item in
            model.frames[item.id].map { $0.midY - middle > 300 && $0.midY - middle < 600 } ?? false
        }) {
            let before = visibleRect.minY
            model.select(near, scroll: true)
            let gliding = gallery?.gliding == true
            // Early, with most of the way still to go: the glide starts fast and eases out.
            for _ in 0..<50 where visibleRect.minY == before { try await Task.sleep(for: .milliseconds(2)) }
            let places = try await trail([(0, 5)], for: 1500).map(\.y)
            let from = places.first ?? 0, settled = places.last ?? 0
            // Once it turns up, it never goes down again.
            let turn = places.indices.dropFirst().first { places[$0] < places[$0 - 1] } ?? places.count
            let bounced = places.indices.dropFirst(turn + 1).contains { places[$0] > places[$0 - 1] + 1 }
            print("Wheel against a glide", gliding ? "gliding" : "NOT GLIDING", "from", before, "glided to", from, "stepped to", settled,
                  settled < from - 25 && !bounced ? "won" : "LOST")
            if !gliding || settled >= from - 25 || bounced { failures += 1 }
        } else {
            print("Wheel against a glide: NO TILE below")
            failures += 1
        }
    }

    // An item opened while a long step is easing in: the gallery behind stops where it
    // was opened, and closing the item comes back to that place.
    func openMidStep() async throws {
        _ = try await trail([(0, -40)], for: 40)
        if let (opened, back) = try await openAndClose() {
            print("Wheel then open mid-step", opened, "back", back, abs(back - opened) <= 10 ? "kept" : "MOVED")
            if abs(back - opened) > 10 { failures += 1 }
        } else {
            failures += 1
        }
    }

    // After a seek, a step that has come to rest: closing an item comes back to the
    // step's place, not to the seek's.
    func openAfterASeek() async throws {
        func below() -> MediaItem? {
            model.filtered.first { item in
                model.frames[item.id].map { $0.midY - visibleRect.midY > 300 && $0.midY - visibleRect.midY < 600 } ?? false
            }
        }
        for _ in 0..<50 where below() == nil { try await Task.sleep(for: .milliseconds(20)) }
        if let below = below() {
            model.select(below, scroll: true)
            try await Task.sleep(for: .milliseconds(1500))
            _ = try await trail([(0, 5)], for: 600)
            if let (opened, back) = try await openAndClose() {
                print("Wheel after a seek, then open", opened, "back", back, abs(back - opened) <= 10 ? "kept" : "MOVED")
                if abs(back - opened) > 10 { failures += 1 }
            } else {
                failures += 1
            }
        } else {
            print("Wheel after a seek: NO TILE below")
            failures += 1
        }
    }

    // Mid-scroll, tiles passing under the pointer change nothing (no lift, no backdrop, no
    // preview); once the gallery is still, the hover is what's under the pointer. The tiles are
    // passed only while the gallery is seen moving, each one other than the hovered.
    func hoverMidScroll() async throws {
        let hovered = model.hoveredID
        // Where the pointer rests is a tile chosen here: in a run the gallery's own answer is the
        // hover the run set, so a rest that followed it would prove nothing.
        let resting = model.filtered.first { $0.id != hovered && model.frames[$0.id]?.intersects(visibleRect) == true }
        model.underPointerOverride = { resting.map { ($0.id, false) } }
        _ = model.gallery?.wheelStep(lines: -2, at: point)
        for _ in 0..<100 where !model.scrolling { try await Task.sleep(for: .milliseconds(4)) }
        var changed = false
        var passed = 0
        var steps = 0
        let scrolled = Date()
        while model.scrolling, Date().timeIntervalSince(scrolled) < 0.6 {
            if steps % 2 == 0 { _ = model.gallery?.wheelStep(lines: -2, at: point) }
            let passing = model.filtered.filter { $0.id != hovered && model.frames[$0.id]?.intersects(visibleRect) == true }
            if !passing.isEmpty, model.scrolling {
                model.hover(passing[steps % passing.count], inside: true)
                passed += 1
            }
            if model.hoveredID != hovered { changed = true }
            steps += 1
            try await Task.sleep(for: .milliseconds(30))
        }
        try await Task.sleep(for: .milliseconds(500))
        let rested = resting != nil && model.hoveredID == resting?.id
        model.underPointerOverride = nil
        print("Wheel hover mid-scroll", changed ? "CHANGED" : "held", "then", rested ? "followed the pointer" : "STUCK",
              "after", passed, "tiles passed", passed > 0 ? "" : "(NONE WHILE MOVING)")
        if changed || !rested || passed == 0 { failures += 1 }
    }

    // Middle-click scrolling: with the pointer 200 pt below its still point, down at
    // that speed; it stops where it is when it ends, and SwiftUI keeps that place.
    func middleClick() async throws {
        let before = visibleRect.minY
        gallery?.autoscroll(distance: 200)
        try await Task.sleep(for: .milliseconds(500))
        gallery?.autoscroll(distance: nil)
        let ended = visibleRect.minY
        try await Task.sleep(for: .milliseconds(300))
        let expected = AutoScroll.speed(distance: 200) * 0.5
        let paced = ended - before > expected * 0.6 && ended - before < expected * 1.4
        let stayed = abs(visibleRect.minY - ended) <= 0.5
        let kept = try await openAndClose().map { abs($0.back - $0.opened) <= 10 } ?? false
        print("Wheel middle-click scrolled", ended - before, "of about", expected, paced ? "paced" : "OFF PACE",
              stayed ? "stopped" : "DRIFTED", kept ? "kept" : "MOVED")
        if !paced || !stayed || !kept { failures += 1 }
    }

    // The jump buttons: mid-gallery both show; to the end, then back to the very top,
    // each landing exactly, with only the button that still has somewhere to go.
    func jumpButtons() async throws {
        try await Task.sleep(for: .milliseconds(600))
        let both = model.canJumpUp && model.canJumpDown
        try run.writePNG("wheel-edges")
        model.gallery?.jumpToEdge(top: false)
        try await Task.sleep(for: .milliseconds(1200))
        let end = gallery?.range ?? (offset: 0, max: -1)
        let atEnd = abs(end.offset - end.max) <= 0.5 && model.canJumpUp && !model.canJumpDown
        model.gallery?.jumpToEdge(top: true)
        try await Task.sleep(for: .milliseconds(1200))
        let start = gallery?.range ?? (offset: -1, max: 0)
        let atTop = abs(start.offset) <= 0.5 && !model.canJumpUp && model.canJumpDown
        print("Wheel jump buttons", both ? "both mid-gallery" : "NOT BOTH", "end", end.offset, "of", end.max,
              atEnd ? "landed" : "MISSED", "top", start.offset, atTop ? "landed" : "MISSED")
        if !both || !atEnd || !atTop { failures += 1 }
    }

    // To the end, then an item opened at once, before the jump's last screen has begun: that
    // screen never glides on behind the stage, so the gallery comes back short of the end. (Where
    // short of it varies: an instant jump made as the gallery hides lands as SwiftUI lays it out.)
    func endThenOpenAtOnce() async throws {
        model.gallery?.jumpToEdge(top: false)
        if try await openAndClose() != nil, let place = gallery?.range {
            let kept = place.offset < place.max - 100
            print("Wheel end, then open at once", place.offset, "of", place.max, kept ? "short of the end" : "GLIDED ON")
            if !kept { failures += 1 }
        } else {
            failures += 1
        }
    }

    // A trackpad's (precise) scrolling never reaches the wheel.
    func trackpadLeftAlone() {
        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -30, wheel2: 0, wheel3: 0),
           let event = NSEvent(cgEvent: cg) {
            let taken = model.scroll(event)
            print("Wheel trackpad event", event.hasPreciseScrollingDeltas ? "precise" : "NOT PRECISE", taken ? "TAKEN" : "left alone")
            if !event.hasPreciseScrollingDeltas || taken { failures += 1 }
        }
    }
}
#endif
