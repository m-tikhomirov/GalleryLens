#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    func switches() async throws -> Never {
        // Section changes around a selected photo: Gallery, All (where earlier days
        // push it down), back, again. It must be on screen after each switch.
        @MainActor func onScreen(_ id: String) -> Bool { model.frames[id].map { $0.intersects(visibleRect) } ?? false }
        let photos = model.filtered.filter { $0.kind == .still }
        let picks = [photos.first, photos.dropFirst(photos.count / 2).first, photos.last].compactMap { $0 }
        var misses = 0, switches = 0
        for target in picks {
            model.setFilter(.gallery)
            try await Task.sleep(for: .milliseconds(600))
            model.select(target, scroll: true)
            try await Task.sleep(for: .milliseconds(900))
            for filter in [Filter.all, .gallery, .all, .gallery] {
                model.setFilter(filter)
                try await Task.sleep(for: .milliseconds(600))
                for _ in 0..<20 where !onScreen(target.id) { try await Task.sleep(for: .milliseconds(60)) }
                switches += 1
                if !onScreen(target.id) {
                    misses += 1
                    print("Missed switch to", filter.rawValue, target.id, model.frames[target.id].map { "\($0)" } ?? "not made",
                          "visible", visibleRect.minY, gallery?.describePlace(target.id) ?? "")
                }
            }
        }
        print("Switches", switches, "misses", misses)
        exit(misses == 0 ? 0 : 9)
    }
}
#endif
