import MediaIndex

/// The order and its day lookup are computed together, on the same executor as the sort.
struct Arrangement: Sendable {
    let sections: [GallerySection]
    let items: [MediaItem]
    let byDay: [String: [MediaItem]]

    init(_ source: [MediaItem], filter: Filter, choice: SortChoice) {
        let members = filter == .all ? source : source.filter(filter.includes)
        sections = Grouping.sections(members, choice)
        items = sections.flatMap(\.items)
        byDay = Dictionary(grouping: items, by: \.day)
    }
}

/// Sorts and groups a section, then hands the groups over: at once for a small one, from off the
/// main actor for a big one. Every request takes a number, and only the latest is applied, so a
/// slow provisional sort can never replace a later list.
@MainActor final class Arranger {
    /// Sections bigger than this are sorted off the main actor.
    nonisolated static let offMainSort = 1000
    private var task: Task<Void, Never>?
    private(set) var request = 0
    /// A sort is under way off the main actor; what shows is the last committed list.
    private(set) var arranging = false
    #if DEBUG
    /// The harness holding a big sort back before it lands.
    var delay: Duration?
    #endif

    func arrange(_ members: [MediaItem], _ choice: SortChoice, apply: @escaping @MainActor ([GallerySection]) -> Void) {
        arrange(members, choice, filter: .all, count: members.count) { apply($0.sections) }
    }

    func arrange(_ items: [MediaItem], _ choice: SortChoice, filter: Filter, count: Int,
                 apply: @escaping @MainActor (Arrangement) -> Void) {
        request &+= 1
        task?.cancel()
        guard count > Self.offMainSort else {
            arranging = false
            apply(Arrangement(items, filter: filter, choice: choice))
            return
        }
        let request = self.request
        arranging = true
        task = Task { [weak self] in
            let arrangement = await Task.detached(priority: .userInitiated) {
                Arrangement(items, filter: filter, choice: choice)
            }.value
            #if DEBUG
            if let delay = self?.delay { try? await Task.sleep(for: delay) }
            #endif
            guard let self, !Task.isCancelled, request == self.request else { return }
            arranging = false
            apply(arrangement)
        }
    }

    /// Lets go of any sort under way: its result is never applied.
    func cancel() {
        task?.cancel()
        request &+= 1
        arranging = false
    }
}
