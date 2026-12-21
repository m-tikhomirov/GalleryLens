#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    // GALLERYLENS_SCALE=<count>: in the section and order asked for, every target lands on
    // screen, three laps over; then requests that overlap each end on screen.
    func scale(_ scale: String) async throws {
        let check = try await ScaleCheck.prepare(self, expected: scale == "1" ? 5000 : Int(scale) ?? 5000)
        try await check.laps()
        try await check.overlaps()
        guard check.misses == 0 else { exit(9) }
        NSApp.terminate(nil)
    }
}

/// The scale check's parts, and what they share: the section, order and list asked for, the
/// places in it gone to, and the misses so far.
@MainActor private final class ScaleCheck {
    let run: HarnessRun
    let section: Filter
    let choice: SortChoice
    let expected: Int
    let list: [MediaItem]
    private let targets: [Int]
    var misses = 0
    var model: ViewerModel { run.model }
    var gallery: GalleryScroller? { run.gallery }
    var visibleRect: CGRect { run.visibleRect }

    private init(run: HarnessRun, section: Filter, choice: SortChoice, expected: Int, list: [MediaItem]) {
        self.run = run
        self.section = section
        self.choice = choice
        self.expected = expected
        self.list = list
        let step = max(1, expected / 25)
        targets = Array(stride(from: 0, to: expected, by: step)) + (max(0, expected - 5)..<expected)
    }

    /// Subfolders, made-up items, the section and the order, as asked for; then that list,
    /// committed and dealt, `expected` long.
    static func prepare(_ run: HarnessRun, expected: Int) async throws -> ScaleCheck {
        let model = run.model
        try await run.includeSubfolders()
        // GALLERYLENS_INJECT=videos|live: 5,000 made-up videos or Live Photos of varied
        // lengths for the Length laps. Nothing is written anywhere.
        if let kind = run.environment["GALLERYLENS_INJECT"] {
            model.replace(SnapshotHarness.injected(kind == "live" ? .live : .video, count: 5000))
            for _ in 0..<300 where model.items.count != 5000 { try await Task.sleep(for: .milliseconds(20)) }
        }
        // The section to check (GALLERYLENS_SECTION) and the order (GALLERYLENS_ORDER=
        // <order>[,reversed]) are what was asked for, kept apart from what shows.
        var section = model.filter
        if let name = run.environment["GALLERYLENS_SECTION"] {
            guard let asked = Filter(rawValue: name) else { print("No section", name); exit(10) }
            section = asked
            model.setFilter(asked)
            // A big section shows once sorted; its orders apply only then.
            guard try await run.showing(asked) else { print("Section not committed:", model.filter.rawValue); exit(11) }
        }
        var choice = model.sort
        if let spec = run.environment["GALLERYLENS_ORDER"]?.split(separator: ",") {
            guard let order = spec.first.flatMap({ SortOrder(rawValue: String($0)) }) else { print("No order", spec); exit(10) }
            choice = SortChoice(order: order, ascending: spec.contains("reversed") ? !order.ascendingByDefault : nil)
            if model.sort.order != order { model.setSort(order) }
            if model.sort.ascending != choice.ascending { model.reverseSort() }
        }
        // A big section sorts off the main actor: wait for the committed list in the
        // asked-for section and order, its deal done, and fail rather than run on.
        guard try await run.dealt(), committed(model, section, choice) else {
            print("Not committed:", model.filter.rawValue, model.sort.order.rawValue, model.arranging, "asked", section.rawValue, choice.order.rawValue)
            exit(11)
        }
        try await Task.sleep(for: .milliseconds(400))
        let list = model.filtered
        print("Section", model.filter.rawValue, "items", list.count)
        guard list.count == expected else { exit(8) }
        if run.environment["GALLERYLENS_THUMBS"] != nil {
            let start = ContinuousClock.now
            await Thumbnails.shared.prefetch(list)
            print("Thumbnails", list.count, start.duration(to: .now))
        }
        return ScaleCheck(run: run, section: section, choice: choice, expected: expected, list: list)
    }

    private static func committed(_ model: ViewerModel, _ section: Filter, _ choice: SortChoice) -> Bool {
        !model.arranging && !model.regroup.active && model.filter == section && model.sort == choice
            && model.regroup.handledRevision == model.sortRevision
    }

    /// Each target gone to in turn, three times over.
    func laps() async throws {
        for lap in 0..<3 {
            // Each lap runs on the section, count and order it was asked for.
            guard Self.committed(model, section, choice), model.filtered.count == expected, model.filtered.map(\.id) == list.map(\.id) else {
                print("Lap", lap, "on", model.filter.rawValue, model.filtered.count, model.sort.order.rawValue, "expected", choice.order.rawValue)
                exit(10)
            }
            print("Lap", lap, section.rawValue, expected, choice.order.rawValue, choice.ascending ? "up" : "down")
            for index in targets {
                let id = list[index].id
                model.select(list[index], scroll: true)
                try await Task.sleep(for: .milliseconds(540))
                for _ in 0..<30 where !onScreen(id) { try await Task.sleep(for: .milliseconds(60)) }
                if !onScreen(id) {
                    misses += 1
                    let section = model.sections.first { $0.items.contains { $0.id == id } }
                    print("Missed", lap, index, model.frames[id].map { "\($0)" } ?? "not made", "visible", visibleRect.minY,
                          "group", section?.id ?? "-", section?.items.count ?? 0,
                          "grid", gallery?.gridFrames[section?.id ?? ""].map { "\($0.minY)…\($0.maxY)" } ?? "-", gallery?.describePlace(id) ?? "")
                }
            }
            try await Task.sleep(for: .seconds(1))
            print("Scroll pass", lap, "misses", misses, "visible frames", model.frames.count, "thumb bytes", await Thumbnails.shared.cost)
        }
    }

    /// Requests that overlap: a short glide cut into by a long jump, and an arrow key held
    /// down. Each must end on screen, with tiles built around it.
    func overlaps() async throws {
        var overlaps = 0
        for index in targets where index + 1 < expected {
            model.select(list[index], scroll: true)
            try await Task.sleep(for: .milliseconds(600))
            model.select(list[index + 1], scroll: true)
            try await Task.sleep(for: .milliseconds(40))
            let far = list[(index + expected / 2) % expected]
            model.select(far, scroll: true)
            try await Task.sleep(for: .milliseconds(600))
            try await check("short then long", far.id)
            overlaps += 1
        }
        for index in targets.prefix(8) {
            model.select(list[index], scroll: true)
            try await Task.sleep(for: .milliseconds(600))
            for _ in 0..<24 {
                model.vertical(1)
                try await Task.sleep(for: .milliseconds(35))
            }
            try await Task.sleep(for: .milliseconds(600))
            try await check("held arrow", model.selectedID ?? "")
            overlaps += 1
        }
        print("Overlaps", overlaps, "misses", misses)
    }

    /// Landed means on screen, not merely made by a lazy column.
    func onScreen(_ id: String) -> Bool { model.frames[id].map { $0.intersects(visibleRect) } ?? false }

    private func built() -> Int { model.frames.values.filter { $0.intersects(visibleRect) }.count }

    func check(_ label: String, _ id: String) async throws {
        for _ in 0..<30 where !onScreen(id) { try await Task.sleep(for: .milliseconds(60)) }
        if !onScreen(id) || built() < 4 {
            misses += 1
            print("Missed", label, id, model.frames[id].map { "\($0)" } ?? "not made", "built", built(), "visible", visibleRect.minY,
                  gallery?.describePlace(id) ?? "")
        }
    }
}
#endif
