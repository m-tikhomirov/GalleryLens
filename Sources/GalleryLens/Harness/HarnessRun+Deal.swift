#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    // GALLERYLENS_DEAL=1: the deal's anchor stays put, rapid reversals settle with nothing
    // left hidden, and a reversal from the very top stays on the hero.
    func deal() async throws -> Never {
        guard try await ready() else { print("Fixture never ready"); exit(13) }
        print("Fixture", model.items.count, model.recursive ? "with subfolders" : "top level")
        let check = DealCheck(run: self)
        // In this order: each leaves the gallery, the pointer and the window as the next expects.
        try await check.anchorOffTheMiddle()
        try await check.drawnAnchor()
        try await check.pointerMidDeal()
        try await check.resizeAcrossColumns()
        try await check.rapidReversals()
        try await check.certainReturn()
        try await check.settledAfterReversals()
        try await check.resizeBeforeTheSortLands()
        try await check.twoOrdersInOneTurn()
        try await check.crossFade()
        try await check.seekUnderReduceMotion()
        try await check.fromTheTop()
        try await check.topWithAResize()
        try await check.secondOrderBeforeTheRetake()
        print("Deal failures", check.failures)
        exit(check.failures == 0 ? 0 : 9)
    }
}

/// The deal check's cases, and what they share: the failures so far, the window's screen as
/// it was before the resize case (the reversals after it count cards against it), and the
/// place at the very top.
@MainActor private final class DealCheck {
    let run: HarnessRun
    var failures = 0
    var screen = CGRect.zero
    var top: CGFloat = 0
    var model: ViewerModel { run.model }
    var gallery: GalleryScroller? { run.gallery }
    var visibleRect: CGRect { run.visibleRect }

    init(run: HarnessRun) { self.run = run }

    func settled() async throws {
        guard try await run.dealt() else { print("Deal never settled"); exit(9) }
        try await Task.sleep(for: .milliseconds(100))
    }

    /// The latest change's deal has started (its sort committed, a big one off the main
    /// actor, and handled by the gallery) and given its cards their destinations.
    func flown() async throws -> Bool {
        for _ in 0..<200 {
            let started = !model.arranging && model.regroup.handledRevision == model.sortRevision && model.regroup.active
            if started && model.regroup.flown == model.regroup.generation { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    // Counted once the deal has given its cards their destinations, and only a live
    // deal's cards headed on screen, a newcomer's first frame in depth (scale 0.9)
    // aside: a finished deal's may be fading out on purpose.
    private func invisible() async throws -> Int {
        guard try await flown() else { return 0 }
        return model.regroup.cards.filter { $0.opacity == 0 && $0.scale != 0.9 && screen.contains($0.center) }.count
    }

    // An anchor off the middle: one tile centred, then another on screen selected without
    // scrolling, well away from the middle and with room to keep its place unclamped.
    func anchorOffTheMiddle() async throws {
        guard let centre = model.filtered.dropFirst(model.filtered.count * 2 / 3).first else { print("No anchor"); exit(13) }
        model.select(centre, scroll: true)
        try await Task.sleep(for: .milliseconds(600))
        for _ in 0..<50 where !(model.frames[centre.id]?.intersects(visibleRect) ?? false) {
            try await Task.sleep(for: .milliseconds(40))
        }
        let view = CGRect(origin: .zero, size: model.window?.contentView?.bounds.size ?? .zero)
        let middle = view.midY
        guard let target = model.filtered.first(where: { item in
            guard let drawn = gallery?.shownRect(item.id) else { return false }
            return view.insetBy(dx: 0, dy: 60).contains(drawn) && abs(drawn.midY - middle) >= 150
        }) else { print("No off-centre tile on screen"); exit(13) }
        model.select(target)
        let before = gallery?.shownRect(target.id)
        model.setSort(.name)
        try await settled()
        let after = gallery?.shownRect(target.id)
        let range = gallery?.range ?? (offset: 0, max: 0)
        let unclamped = range.offset > 1 && range.offset < range.max - 1
        let kept = before.flatMap { b in after.map { abs($0.minY - b.minY) <= 3 } } ?? false
        print("Anchor", target.id, "off middle by", Int(abs((before?.midY ?? middle) - middle)), before?.minY ?? -1, after?.minY ?? -1,
              kept ? "kept" : "MOVED", unclamped ? "unclamped" : "CLAMPED", gallery?.describePlace(target.id).prefix(90) ?? "")
        if !kept || !unclamped || abs((before?.midY ?? middle) - middle) < 150 { failures += 1 }
    }

    // With the pointer off centre, the anchor as drawn (pointer and scroll drift of its
    // column included) keeps its place through a reversal that changes its depth.
    func drawnAnchor() async throws {
        model.debugPointer = CGPoint(x: 0.8, y: -0.7)
        try await Task.sleep(for: .milliseconds(1500))
        if let id = model.selectedID {
            let before = gallery?.shownRect(id)?.minY
            model.reverseSort()
            try await settled()
            let after = gallery?.shownRect(id)?.minY
            let kept = before.flatMap { b in after.map { abs($0 - b) <= 3 } } ?? false
            print("Drawn anchor", id, before ?? -1, after ?? -1, kept ? "kept" : "MOVED")
            if !kept { failures += 1 }
        }
    }

    // The pointer moving mid-deal: the columns hold still until the deal ends, so the
    // anchor's card is still headed exactly for its drawn tile; afterwards it catches up.
    func pointerMidDeal() async throws {
        if let id = model.selectedID {
            model.reverseSort()
            let started = ContinuousClock.now
            for _ in 0..<200 where !(model.regroup.active && model.regroup.flown == model.regroup.generation && !model.arranging) {
                try await Task.sleep(for: .milliseconds(10))
            }
            model.debugPointer = CGPoint(x: -0.9, y: 0.9)
            try await Task.sleep(for: .milliseconds(60))
            let card = model.regroup.cards.first { $0.id == id }?.center
            let sampled = started.duration(to: .now)
            let drawn = gallery?.shownRect(id)
            let held = card.flatMap { c in drawn.map { hypot($0.midX - c.x, $0.midY - c.y) < 1 } } ?? true
            try await settled()
            let after = gallery?.shownRect(id)
            let resumed = drawn.flatMap { d in after.map { abs($0.midX - d.midX) > 2 } } ?? false
            print("Pointer mid-deal", id, "card on tile", held, "pointer resumed", resumed,
                  "(card \(card == nil ? "landed" : "flying") at \(Int(sampled / .milliseconds(1))) ms, settled at \(Int(started.duration(to: .now) / .milliseconds(1))) ms)")
            if !held || !resumed { failures += 1 }
            model.debugPointer = CGPoint(x: 0.8, y: -0.7)
            try await Task.sleep(for: .milliseconds(1500))
        }
    }

    // A resize across the column threshold mid-flight: the deal ends at once (its cards
    // were bound for the old layout), nothing stays hidden, the selection stays in view.
    func resizeAcrossColumns() async throws {
        screen = CGRect(origin: .zero, size: model.window?.contentView?.bounds.size ?? .zero)
        if let window = model.window, let id = model.selectedID {
            let size = window.contentView?.bounds.size ?? .zero
            let before = model.columns
            model.reverseSort()
            guard try await flown() else { print("Resize deal never flew"); exit(9) }
            window.setContentSize(CGSize(width: size.width > GalleryGeometry.wide ? 1200 : 1400, height: size.height))
            try await Task.sleep(for: .milliseconds(80))
            let ended = !model.regroup.active && model.regroup.cards.isEmpty
            try await Task.sleep(for: .milliseconds(900))
            let hidden = model.filtered.filter { model.regroup.hides($0.id) }.count
            let onScreen = model.frames[id].map { $0.intersects(visibleRect) } ?? false
            print("Resize mid-deal columns", before, "→", model.columns, "ended", ended, "hidden", hidden, "selection on screen", onScreen)
            if before == model.columns || !ended || hidden > 0 || !onScreen { failures += 1 }
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(900))
            // Back at its width, a plain reflow (no deal under way) keeps the scroll offset and
            // can leave the selection off screen: bring it back for the checks that follow.
            if let item = model.selected {
                model.select(item, scroll: true)
                for _ in 0..<75 where !(model.frames[id]?.intersects(visibleRect) ?? false) {
                    try await Task.sleep(for: .milliseconds(40))
                }
                try await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    // Rapid reversals, each landing mid-flight of the last; no card bound for a
    // place on screen stays invisible (one brought back by a reversal returns whole).
    func rapidReversals() async throws {
        var vanished = 0
        for _ in 0..<3 {
            model.reverseSort()
            try await Task.sleep(for: .milliseconds(110))
            vanished += try await invisible()
        }
        // An order change sends some cards off screen; switching straight back brings them back.
        try await settled()
        for order in [SortOrder.date, .name, .date] {
            model.setSort(order)
            try await Task.sleep(for: .milliseconds(110))
            vanished += try await invisible()
        }
        print("Vanished cards", vanished)
        if vanished > 0 { failures += 1 }
    }

    // A certain return: Name scatters the photos around the selection off screen, and
    // Date at once brings them back while they're still leaving. Each must come back
    // visible. Needs a gallery long enough for photos to leave (a thousand or more).
    func certainReturn() async throws {
        try await settled()
        if model.filtered.count >= 1_000 {
            model.setSort(.date)
            try await settled()
            model.setSort(.name)
            guard try await flown() else { print("Name deal never flew"); exit(9) }
            let left = model.regroup.leaving.count
            model.setSort(.date)
            guard try await flown() else { print("Date deal never flew"); exit(9) }
            let back = model.regroup.cards.filter { model.regroup.returning.contains($0.id) }
            let unseen = back.filter { $0.opacity < 1 && screen.contains($0.center) }.count
            print("Return: left", left, "came back", back.count, "invisible", unseen)
            if back.isEmpty || unseen > 0 { failures += 1 }
        } else {
            print("Return: skipped, too few photos to leave the screen")
        }
    }

    // Settled right after the rapid changes: no cards, nothing hidden, the selection on screen.
    func settledAfterReversals() async throws {
        try await settled()
        let hidden = model.filtered.filter { model.regroup.hides($0.id) }.count
        let onScreen = model.selectedID.map { id in model.frames[id].map { $0.intersects(visibleRect) } ?? false } ?? false
        print("Reversals cards", model.regroup.cards.count, "hidden", hidden, "selection on screen", onScreen,
              model.selectedID ?? "-", gallery?.describePlace(model.selectedID ?? "").prefix(120) ?? "")
        if !model.regroup.cards.isEmpty || hidden > 0 || !onScreen { failures += 1 }
    }

    // A small height-only resize while a big sort is still running: the change of order is
    // still dealt when it lands, the selected tile, fully on screen, kept where it was.
    func resizeBeforeTheSortLands() async throws {
        if model.filtered.count > 1_000, let window = model.window, let id = model.selectedID {
            let size = window.contentView?.bounds.size ?? .zero
            let before = gallery?.shownRect(id)
            let visible = before.map { CGRect(origin: .zero, size: size).contains($0) } ?? false
            model.debugSortDelay = .milliseconds(500)
            let revision = model.sortRevision
            model.reverseSort()
            try await Task.sleep(for: .milliseconds(80))
            let pending = model.arranging && model.sortRevision == revision
            window.setContentSize(CGSize(width: size.width, height: size.height + 24))
            try await settled()
            model.debugSortDelay = nil
            let after = gallery?.shownRect(id)?.minY
            let kept = before.flatMap { b in after.map { abs($0 - b.minY) <= 3 } } ?? false
            print("Resize before the sort lands: pending", pending, "fully visible", visible, "anchor", id,
                  before?.minY ?? -1, after ?? -1, kept ? "kept" : "MOVED")
            if !pending || !visible || !kept { failures += 1 }
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(600))
        }
    }

    // Two changes of order in one turn on a small gallery (the first sorted at once, its
    // layout never drawn): the deal goes from what was on screen to the last order, the
    // selected tile, which moves far in the list, kept where it was.
    func twoOrdersInOneTurn() async throws {
        if model.filtered.count <= 1_000 {
            model.setSort(.date)
            try await settled()
            if !model.sort.ascending { model.reverseSort(); try await settled() }
            let final = Grouping.sections(model.filtered, SortChoice(order: .name, ascending: false)).flatMap(\.items)
            let screenRect = CGRect(origin: .zero, size: model.window?.contentView?.bounds.size ?? .zero)
            let candidates = model.filtered.enumerated().filter { gallery?.shownRect($0.element.id).map(screenRect.contains) ?? false }
            if let pick = candidates.max(by: { a, b in
                abs((final.firstIndex(of: a.element) ?? 0) - a.offset) < abs((final.firstIndex(of: b.element) ?? 0) - b.offset)
            }) {
                let id = pick.element.id
                model.select(pick.element)
                try await Task.sleep(for: .milliseconds(300))
                let before = gallery?.shownRect(id)?.minY
                model.setSort(.name)
                model.reverseSort()
                try await settled()
                let after = gallery?.shownRect(id)?.minY
                let moved = abs((final.firstIndex(of: pick.element) ?? 0) - pick.offset)
                let kept = before.flatMap { b in after.map { abs($0 - b) <= 3 } } ?? false
                print("Two orders in one turn: anchor", id, "moved by", moved, "of", model.filtered.count, "places,",
                      before ?? -1, after ?? -1, kept ? "kept" : "MOVED", model.sort.order.rawValue, model.sort.ascending ? "up" : "down")
                if !kept || moved < model.filtered.count / 4 || model.sort != SortChoice(order: .name, ascending: false) { failures += 1 }
            } else {
                print("Two orders in one turn: no tile on screen"); failures += 1
            }
        }
    }

    // Reduce Motion: a cross-fade that clears, nothing left hidden, the anchor kept.
    func crossFade() async throws {
        try await settled()
        model.debugReduceMotion = true
        try await Task.sleep(for: .milliseconds(300))
        if let id = model.selectedID {
            let before = gallery?.shownRect(id)?.minY
            model.reverseSort()
            try await settled()
            let after = gallery?.shownRect(id)?.minY
            let kept = before.flatMap { b in after.map { abs($0 - b) <= 3 } } ?? false
            let hidden = model.filtered.filter { model.regroup.hides($0.id) }.count
            print("Cross-fade anchor", id, before ?? -1, after ?? -1, kept ? "kept" : "MOVED", "cards", model.regroup.cards.count, "hidden", hidden)
            if !kept || !model.regroup.cards.isEmpty || hidden > 0 { failures += 1 }
        }
    }

    // A seek asked while Reduce Motion is on, of a gallery that appeared before it was, never
    // glides; once it's off again, the same seek does.
    func seekUnderReduceMotion() async throws {
        if let item = model.selected {
            model.select(item, scroll: true)
            let still = gallery?.gliding == false
            model.debugReduceMotion = nil
            try await Task.sleep(for: .milliseconds(300))
            model.select(item, scroll: true)
            let glides = gallery?.gliding == true
            print("Seek under Reduce Motion", still ? "instant" : "GLIDED", "then", glides ? "glides" : "INSTANT")
            if !still || !glides { failures += 1 }
            try await Task.sleep(for: .milliseconds(700))
        }
        model.debugReduceMotion = nil
        try await Task.sleep(for: .milliseconds(300))
        try await settled()
    }

    // From the very top of a small window: nothing on screen to anchor, so it stays.
    func fromTheTop() async throws {
        model.window?.setContentSize(CGSize(width: 860, height: 600))
        model.setSort(.date)
        try await settled()
        model.select(model.filtered[0], scroll: false)
        model.requestScrollToTop()
        try await Task.sleep(for: .milliseconds(800))
        top = visibleRect.minY
        model.reverseSort()
        try await settled()
        print("Top", top, "→", visibleRect.minY)
        if abs(visibleRect.minY - top) > 1 { failures += 1 }
    }

    // Again with the first item selected (last once reversed) and a resize mid-deal: still
    // no anchor, so nothing seeks; the selection's new place at the end is no reason to.
    func topWithAResize() async throws {
        if let window = model.window {
            model.select(model.filtered[0], scroll: false)
            let size = window.contentView?.bounds.size ?? .zero
            model.reverseSort()
            let dealing = try await flown()
            window.setContentSize(CGSize(width: size.width + 60, height: size.height))
            try await Task.sleep(for: .milliseconds(900))
            try await settled()
            let last = model.filtered.last?.id == model.selectedID
            print("Top with a resize", top, "→", visibleRect.minY, "dealing", dealing, "selection last", last)
            if !dealing || !last || abs(visibleRect.minY - top) > 1 { failures += 1 }
        }
    }

    // A big sort held back at the top of a tall window (the newest tiles under the hero),
    // resized to the hero alone, and before the resize's retake a second order asked for
    // there, one that sends those tiles to the far end (Date, oldest first): the second has
    // no anchor, and the first's never comes back to it; the view stays at the top.
    func secondOrderBeforeTheRetake() async throws {
        if model.filtered.count > 1_000, let window = model.window {
            window.setContentSize(CGSize(width: 1380, height: 1200))
            model.setSort(.date)
            try await settled()
            if model.sort.ascending { model.reverseSort() }
            try await settled()
            model.requestScrollToTop()
            try await Task.sleep(for: .milliseconds(800))
            let tall = visibleRect
            let tiles = model.frames.values.contains { $0.intersects(tall) }
            model.debugSortDelay = .milliseconds(500)
            model.setSort(.name)
            try await Task.sleep(for: .milliseconds(40))
            window.setContentSize(CGSize(width: 860, height: 600))
            try await Task.sleep(for: .milliseconds(15))
            let heroOnly = !model.frames.values.contains { $0.intersects(visibleRect) }
            model.setSort(.date)
            try await settled()
            model.debugSortDelay = nil
            print("Second order before the retake: tiles at first", tiles, "hero only", heroOnly, "top", tall.minY, "→", visibleRect.minY)
            if !tiles || abs(visibleRect.minY - tall.minY) > 1 { failures += 1 }
        }
    }
}
#endif
