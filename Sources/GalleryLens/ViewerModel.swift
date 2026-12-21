import AppKit
import MediaIndex
import Observation

@MainActor @Observable final class ViewerModel {
    // A mutable stored property settable from outside the model (internal) is so because
    // something outside it writes it: an extension in another file (Stage, Input, FullScreen,
    // PreviewFocus, Slideshow, Actions); the gallery showing (sortPinned, the jump buttons, the
    // link itself); a view, as the window changes; the harness (DEBUG); or a test (requested).
    // Everything else is private or private(set).
    let preferences: Preferences
    private(set) var folder: URL?
    private(set) var error: FolderError?
    /// The folder last refused (`.denied`), where Open Folder… starts so it can be chosen.
    @ObservationIgnored private(set) var refused: URL?
    /// Access to the folder shown, from its bookmark, held while the window shows it.
    @ObservationIgnored private var access: FolderAccess.Grant?
    private(set) var watchRevision = 0
    private(set) var loading = false
    private(set) var items: [MediaItem] = []
    /// The section showing, in its order: what the keyboard, the deck, the pager and a
    /// slideshow walk.
    private(set) var filtered: [MediaItem] = []
    /// Its groups under their headers: days by default, or letters, kinds, bands, folders.
    private(set) var sections: [GallerySection] = []
    /// The order the folder was last given (kept per folder), and its revision: every change
    /// of order or direction deals the gallery anew.
    private(set) var savedSort = SortChoice.standard
    private(set) var sortRevision = 0
    /// The deal that runs when the order changes.
    let regroup = RegroupState()
    /// The gallery has scrolled past its order switch: a copy rides in the title row.
    var sortPinned = false
    /// More than a screen of gallery above what's showing, and below it: the jump buttons show
    /// only then. Set as the scroll crosses those lines, never on every frame.
    var canJumpUp = false
    var canJumpDown = false
    /// The folder chip is open over the title row's middle (hover, recents out).
    var folderChipOpen = false
    /// Changes whenever the groups do, so their layouts are worked out again.
    private(set) var contentRevision = 0
    /// The section showing, and the one the user asked for. They differ only while the asked-for
    /// one has nothing in it (a folder still reading, a song deleted); it comes back by itself.
    private(set) var filter: Filter = .gallery
    private(set) var requestedFilter: Filter = .gallery
    private(set) var selectedID: String?
    private(set) var failures = Set<ThumbnailKey>()
    /// The item under the pointer, on a tile or (`hoveringCover`) the folder's cover: either
    /// lights the backdrop. Each tile watches only its own (`isHovered`), lit for a tile's hover
    /// alone, so the hover moving on redraws the tile it leaves and the one it reaches, not every
    /// tile showing. Set `hoveringCover` first: the tiles follow both once this is set.
    var hoveredID: String? {
        didSet {
            if hoveredID == nil { hoveringCover = false }
            let tile = hoveringCover ? nil : hoveredID
            guard tile != litTile else { return }
            hovers.move(from: litTile, to: tile)
            litTile = tile
        }
    }
    @ObservationIgnored private let hovers = HoverSlots()
    @ObservationIgnored private var litTile: String?
    func isHovered(_ id: String) -> Bool { hovers[id] }
    /// The gallery is moving under the pointer (a trackpad, the wheel, a jump or a seek). Hover
    /// holds as it was until the gallery has been still for 150 ms, then goes to the tile under
    /// the pointer: otherwise each tile sliding under a still pointer would lift, re-light the
    /// backdrop and start its preview, one after another, mid-scroll.
    /// Observed: tiles and the cover stop tilting toward the pointer while it's true, and a Live
    /// Photo's badge waits to play.
    private(set) var scrolling = false
    @ObservationIgnored private var lastScroll = ContinuousClock.now
    /// Where the hero's cover is, in the gallery's space, as it last reported.
    @ObservationIgnored var coverFrame: CGRect?
    /// The hover is the cover's, not a tile's: the same item can be both, and only a tile previews.
    @ObservationIgnored private(set) var hoveringCover = false
    var shortcuts = false
    var columns = 4
    var recursive = false
    private(set) var skippedFolders = 0
    var slideshow: Slideshow?
    /// One preview plays at a time in the whole app; tests give each model its own.
    let preview: Preview
    @ObservationIgnored private(set) var filterChange: ContinuousClock.Instant?
    @ObservationIgnored var queuedShow: Task<Void, Never>?
    @ObservationIgnored private var prefetch: Task<Void, Never>?
    @ObservationIgnored private var openedAt = ContinuousClock.now
    @ObservationIgnored private var hasPreview = false
    var onStage = false
    var stageOrigin: String?
    var zoom = ZoomState()
    var direction = 1
    /// Item full screen, as asked for. The window follows through `reconcileScreen()`.
    var fullScreen = false
    @ObservationIgnored var native = NativeScreen()
    @ObservationIgnored var screen = WindowScreen.inert
    @ObservationIgnored var screenTokens: [NSObjectProtocol] = []
    @ObservationIgnored var screenWatchdog: Task<Void, Never>?
    let deck: PhotoDeck
    let playback = Playback()
    /// The tiles' frames, as the newest view of each reported it in the layout showing.
    @ObservationIgnored private var tileFrames = TileFrames()
    var frames: [String: CGRect] { tileFrames.frames }

    /// Takes a tile's frame report, and says whether it was taken (see `TileFrames.register`).
    @discardableResult func registerFrame(_ id: String, _ frame: CGRect, serial: Int, revision: Int) -> Bool {
        tileFrames.register(id, frame, serial: serial, revision: revision, current: contentRevision)
    }

    /// A tile view leaving (see `TileFrames.release`).
    @discardableResult func releaseFrame(_ id: String, serial: Int) -> Bool {
        tileFrames.release(id, serial: serial)
    }
    @ObservationIgnored var sharing: NSSharingServicePicker?
    /// How Delete reaches the disk; tests put their own in its place.
    @ObservationIgnored var trashing = Trashing()
    /// Items moved to the Trash, by id, until a scan confirms they're gone (see `replace`).
    @ObservationIgnored private var trashed = [String: MediaItem]()
    /// Directories where a file was still changing at the latest scan. A pair may be incomplete
    /// while anything changes (a still or a movie may still pair with one in another directory,
    /// and the scan holds movies back while a still grows anywhere), so nothing is deleted then.
    private var unsettled = Set<String>()
    /// A list is waiting for its sort or being sorted: what's shown isn't final. Observed, so a
    /// Delete button follows it (the pending list and the sorter aren't).
    private(set) var settling = false
    @ObservationIgnored var swipe = NavigationSwipe()
    @ObservationIgnored var keyToken: Any?
    @ObservationIgnored weak var window: NSWindow?
    /// The live Quick Look preview on the front card, when there is one.
    @ObservationIgnored weak var previewView: NSView?
    /// Follows the window's first responder, however focus moves: a click, Tab, or the preview
    /// being taken away.
    @ObservationIgnored var focusWatch: NSKeyValueObservation?
    /// The open song's controls, in the window's SwiftUI space: presses there scrub, never
    /// export or swipe.
    @ObservationIgnored var musicPanelFrame: CGRect?
    /// The open Info panel, in the window's SwiftUI space: its rows scroll under the wheel.
    @ObservationIgnored var infoPanelFrame: CGRect?
    #if DEBUG
    /// The harness holding the pointer somewhere, asking where a tile is drawn on screen, and
    /// standing in for the system's Reduce Motion.
    var debugPointer: CGPoint?
    var debugReduceMotion: Bool?
    /// The harness opening or folding the folder chip, and reading the scroll's place and range.
    var debugChipOpen: Bool?
    /// The harness holding a big sort back before it lands.
    var debugSortDelay: Duration? {
        get { arranger.delay }
        set { arranger.delay = newValue }
    }
    /// The harness asking the gallery to go back to its very top.
    private(set) var topRequest = 0
    func requestScrollToTop() { topRequest &+= 1 }
    /// Where the harness says the pointer rests, in place of the gallery's answer: a check that
    /// drives the real gallery but picks the tile itself. Set for one check, then cleared.
    @ObservationIgnored var underPointerOverride: (() -> (id: String, cover: Bool)?)?
    #endif
    /// Whether that preview holds keyboard focus, kept observable so menus can follow it.
    var previewHasFocus = false
    @ObservationIgnored var setValue: ((URL?) -> Void)?
    /// The gallery showing, set by it as it appears (see `GalleryControls`).
    @ObservationIgnored weak var gallery: (any GalleryControls)?
    /// Where a middle click started scrolling the gallery, in the window from its top left.
    var autoscrollAnchor: CGPoint?
    /// The gallery whose middle-click scrolling set the anchor: only it clears it.
    @ObservationIgnored weak var autoscrollOwner: (any GalleryControls)?
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    /// A file asked for from outside (Finder, a drop) that hasn't been indexed yet.
    @ObservationIgnored var requested: URL?
    @ObservationIgnored private var restoringID: String?
    @ObservationIgnored private var folderSource = Source([])
    /// The section's items by capture day, in its current order: the hero's rings and day
    /// slideshows stay days whatever the order.
    @ObservationIgnored private(set) var byDay = [String: [MediaItem]]()
    /// Sorts the section showing, off the main actor when it's big; only its latest list lands.
    @ObservationIgnored private let arranger = Arranger()
    /// A sort is under way off the main actor; what shows is the last committed list.
    var arranging: Bool { arranger.arranging }
    /// The latest publication, authoritative before it shows.
    private struct Source: Sendable {
        let items: [MediaItem]
        let counts: [Filter: Int]
        let lookup: [String: MediaItem]
        let folderDays: [String: [MediaItem]]
        let days: [String]
        /// A folder change after the first read: newcomers arrive in depth.
        var arrival = false
        /// Its number among publications: one already pending when a change of order was asked
        /// for is part of what that change shows, not news that ends its deal.
        var number = 0

        // A folder subscription prepares one immutable snapshot before hopping
        // to the main actor. Section changes reuse it without rescanning the folder.
        init(_ items: [MediaItem]) {
            var counts = [Filter: Int]()
            var lookup = [String: MediaItem](minimumCapacity: items.count)
            var grouped = [String: [MediaItem]]()
            for item in items {
                lookup[item.id] = item
                for filter in Filter.allCases where filter.includes(item) { counts[filter, default: 0] += 1 }
                let day = item.day
                if day != MediaItem.undatedDay { grouped[day, default: []].append(item) }
            }
            self.items = items
            self.counts = counts
            self.lookup = lookup
            folderDays = grouped
            days = grouped.keys.sorted()
        }
    }
    private var publications = 0
    @ObservationIgnored private var pending: Source?
    /// An item opened into a section still sorting, and what was asked of it meanwhile.
    struct PendingOpen {
        let id: String
        /// The steps taken on it.
        var steps = 0
        /// Space pressed for it: it opens in full screen.
        var fullScreen = false
    }
    @ObservationIgnored private(set) var pendingOpen: PendingOpen?
    var opening: String? { pendingOpen?.id }
    func noteOpeningSteps(_ amount: Int) { pendingOpen?.steps += amount }
    func noteOpeningFullScreen() { pendingOpen?.fullScreen = true }
    /// Lets go of an item still opening: superseded by another request, or gone.
    func cancelOpening() { pendingOpen = nil }
    /// What to run once the next list commits: a superseded request's still run, so a change of
    /// order asked for before a section request still deals.
    @ObservationIgnored private var afterCommit = [() -> Void]()
    /// A section other than the one showing, in the order showing (cached per content).
    @ObservationIgnored private var scopedOrder: (revision: Int, scope: Filter, items: [MediaItem])?
    /// The folder's dated items by capture day, whatever the section: the hero's rings.
    var folderDays: [String: [MediaItem]] { folderSource.folderDays }
    private var lookup: [String: MediaItem] { folderSource.lookup }

    /// Where every picture in the window comes from: tiles, the deck, the backdrop, the hero.
    let thumbnails: Thumbnails

    init(preferences: Preferences = .shared, deck: PhotoDeck = PhotoDeck(), thumbnails: Thumbnails = .shared,
         preview: Preview = .shared) {
        self.preferences = preferences
        self.deck = deck
        self.thumbnails = thumbnails
        self.preview = preview
        deck.failed = { [weak self] item in self?.markFailed(item) }
        playback.failed = { [weak self] item in self?.markFailed(item) }
    }

    func markFailed(_ item: MediaItem) {
        guard lookup[item.id] == item else { return }
        failures.insert(ThumbnailKey(item))
        if playback.item == item {
            playback.stop()
            if let slideshow { slideshow.refresh() }
        }
    }

    var selected: MediaItem? { _ = items; return selectedID.flatMap { lookup[$0] } }
    func item(_ id: String) -> MediaItem? { lookup[id] }
    var focus: MediaItem? { _ = items; return hoveredID.flatMap { lookup[$0] } ?? selected }
    /// Photos and movies that can't be opened.
    var unreadableCount: Int { items.lazy.filter { self.failed($0) }.count }
    func count(_ filter: Filter) -> Int {
        _ = items
        _ = publications
        return (pending ?? folderSource).counts[filter, default: 0]
    }
    /// A photo, movie or song that couldn't be read, or whose picture never came.
    func failed(_ item: MediaItem) -> Bool { item.metadata.failure != nil || failures.contains(ThumbnailKey(item)) }

    /// One rule for the dock, the menu, activation and rescans: a section shows when it has
    /// something in it, except that All hides when it would show exactly what Gallery shows.
    /// Read through the observable items and publication count, so the dock and the menus hear
    /// of a section appearing or emptying with each publication.
    func visible(_ filter: Filter) -> Bool {
        _ = items
        _ = publications
        return Self.visible(filter, in: (pending ?? folderSource).counts)
    }
    private static func visible(_ filter: Filter, in counts: [Filter: Int]) -> Bool {
        counts[filter, default: 0] > 0 && (filter != .all || counts[.all, default: 0] != counts[.gallery, default: 0])
    }
    var visibleFilters: [Filter] { Filter.allCases.filter(visible) }

    /// The asked-for section when it shows, else Gallery, else the first that shows.
    private func effectiveFilter(_ counts: [Filter: Int]) -> Filter {
        if Self.visible(requestedFilter, in: counts) { return requestedFilter }
        if Self.visible(.gallery, in: counts) { return .gallery }
        return Filter.allCases.first { Self.visible($0, in: counts) } ?? .gallery
    }

    /// The order in effect: the folder's saved one wherever it applies (Length in sections
    /// that play, Folder with subfolders), else Date, oldest first. The saved choice stays.
    var sort: SortChoice { effectiveSort(in: filter) }

    /// The folder's capture days, in calendar order: the hero's rings in every order and
    /// section (a day with nothing to play here is shown dimmed, not dropped).
    var days: [String] { _ = items; return folderSource.days }
    private func effectiveSort(in filter: Filter) -> SortChoice {
        savedSort.order.available(in: filter, recursive: recursive) ? savedSort : .standard
    }

    /// Picks an order, in its natural direction, for this folder. Picking the order already
    /// showing as the fallback for a saved one that doesn't apply here saves it as the choice.
    func setSort(_ order: SortOrder) {
        guard order.available(in: filter, recursive: recursive) else { return }
        guard order != sort.order else {
            if savedSort != sort {
                saveSort(sort)
                // A sort under way used the old choice: ask again with this one.
                if arranging { rearrange() }
            }
            return
        }
        changeSort(SortChoice(order: order))
    }

    private func saveSort(_ choice: SortChoice) {
        savedSort = choice
        if let folder { preferences.setSort(choice, for: folder) }
    }

    /// Flips the order in effect.
    func reverseSort() {
        changeSort(SortChoice(order: sort.order, ascending: !sort.ascending))
    }

    private func changeSort(_ choice: SortChoice) {
        // What's on screen now, for the cards to take off from, and the newest publication it knew.
        regroup.publication = publications
        gallery?.captureForDeal()
        saveSort(choice)
        hoveredID = nil
        // A show carries on: the slide showing keeps its time (paused or not); only its
        // neighbours change. A slide that left is handled by the commit.
        rearrange { [weak self] in self?.sortRevision &+= 1 }
    }

    /// Every explicit way of opening an item pins its section, so a later batch can't take it
    /// away: the one showing when it holds the item, else the best one that does.
    func pin(_ item: MediaItem) {
        if filter.includes(item) { pinShowing(); return }
        let home = Filter.home(of: item)
        setFilter(visible(home) ? home : .all)
    }

    /// Keep the section showing, even if it was only standing in for the asked-for one.
    func pinShowing() {
        let other = requestedFilter != filter
        requestedFilter = filter
        // A sort under way was for another section: ask again, for this one, keeping the
        // publication it carries. Asking again for the same one changes nothing.
        if arranging, other { rearrange() }
    }

    func thumbnail(_ item: MediaItem, visible: Bool = true) async -> Thumbnail? {
        let result = await thumbnails.load(item, visible: visible)
        #if DEBUG
        if !hasPreview, result != nil, !Task.isCancelled {
            hasPreview = true
            if Launch.snapshots != nil { print("First thumbnail", openedAt.duration(to: .now)) }
        }
        #endif
        if !Task.isCancelled, result == nil, item.metadata.failure == nil, lookup[item.id] == item {
            markFailed(item)
        }
        return Task.isCancelled ? nil : result
    }

    /// A publication of the folder. It is the source of everything from now on, but shows only
    /// once sorted: for a big section that happens off the main actor, and the items, the section,
    /// its groups and the selection then change together.
    func replace(_ items: [MediaItem], arrival: Bool = false) {
        replace(Source(items), arrival: arrival)
    }

    /// Whether an item has any of these files: the same files, whatever rescan last re-read them
    /// (an oversized package gets a new refresh token each time, the same package all the same).
    private static func lists(_ item: MediaItem, any stamps: [FileStamp]) -> Bool {
        item.stamps.contains { stamp in stamps.contains { stamp.sameFile(as: $0) } }
    }

    /// Whether `item` may be deleted now: it's what the gallery shows under its id, in a list
    /// that is final (not a directory still being read, a publication waiting or a sort under
    /// way, where a Live Photo may not be paired yet), and nothing covers it (a slideshow, the
    /// shortcuts sheet).
    func canDelete(_ item: MediaItem) -> Bool {
        slideshow == nil && !shortcuts && !loading && !settling && !arranging && pending == nil && unsettled.isEmpty
            && lookup[item.id] == item
    }

    /// An item just moved to the Trash: out of the list now, and out of any scan still listing it.
    func dropTrashed(_ item: MediaItem) {
        trashed[item.id] = item
        replace(Source(items.filter { $0.id != item.id }), arrival: false, acknowledging: false)
    }

    /// The directories a scan found still changing.
    func adoptUnsettled(_ directories: Set<String>) {
        unsettled = directories
    }

    /// A new list. From a scan (`acknowledging`), it also settles what was deleted: a scan that
    /// still lists any of a deleted item's very files (same stamps, under any id) began before the
    /// move, and they stay out; one without them, or with other files there (put back, which
    /// changes a file's status time, or replaced), lets them go. A local removal confirms nothing.
    private func replace(_ snapshot: Source, arrival: Bool, acknowledging: Bool = true) {
        var snapshot = snapshot
        if acknowledging {
            // Under any id: caught between a pair's two moves, a scan lists the movie on its own.
            trashed = trashed.filter { _, gone in snapshot.items.contains { Self.lists($0, any: gone.stamps) } }
        }
        if !trashed.isEmpty {
            let gone = trashed.values.flatMap(\.stamps)
            snapshot = Source(snapshot.items.filter { !Self.lists($0, any: gone) })
        }
        // A publication still waiting for its sort is overtaken; whether it arrives as a folder
        // change carries over.
        publications &+= 1
        var source = snapshot
        source.arrival = arrival || pending?.arrival == true
        source.number = publications
        pending = source
        rearrange()
    }

    /// Sorts and groups the latest source (a publication still waiting, else what shows) for
    /// the section it calls for, in the order in effect there, then commits it and runs `then`.
    private func rearrange(_ then: (() -> Void)? = nil) {
        settling = true
        let source = pending ?? folderSource
        let filter = effectiveFilter(source.counts)
        if let then { afterCommit.append(then) }
        arranger.arrange(source.items, effectiveSort(in: filter), filter: filter,
                         count: source.counts[filter, default: 0]) { [weak self] arrangement in
            guard let self else { return }
            commit(source, filter: filter, arrangement: arrangement)
            let run = afterCommit
            afterCommit = []
            run.forEach { $0() }
        }
    }

    /// Shows a sorted source: its items, its section and groups, and the latest selection where
    /// it still shows (else the item now at its place), with the stage and a publication's
    /// side effects following in the same step.
    private func commit(_ source: Source, filter: Filter, arrangement: Arrangement) {
        // Read before anything changes.
        settling = false
        let publication = pending != nil
        let original = selected
        // Where the selection falls when it isn't in the new list: its place, for a rescan of
        // the same section; the first item, in another section.
        let index = filter == self.filter ? filtered.firstIndex { $0.id == selectedID } ?? 0 : 0
        if publication { adopt(source) }
        // A deal under way, or about to start, belongs to the gallery as it was: content newer than
        // its snapshot, or another section, ends it. A publication that was already pending when
        // the order changed lands with that change, and its deal stands.
        if (publication && source.number > regroup.publication) || filter != self.filter { regroup.cancel() }
        showSection(filter, arrangement)
        reselect(falling: index)
        if publication { settlePublication() }
        followStage(from: original)
        openPending()
        if publication { openRequested(in: source) }
    }

    /// A publication's list becomes the folder's: its items, counts and lookup, the failures still
    /// among them, its days, and news of a change after the first read.
    private func adopt(_ source: Source) {
        pending = nil
        folderSource = source
        items = source.items
        if !failures.isEmpty { failures.formIntersection(source.items.lazy.map { ThumbnailKey($0) }) }
        if source.arrival { watchRevision &+= 1 }
    }

    /// The section and its groups show, as a new layout: the old layout's frames go with it.
    private func showSection(_ filter: Filter, _ arrangement: Arrangement) {
        self.filter = filter
        sections = arrangement.sections
        filtered = arrangement.items
        byDay = arrangement.byDay
        contentRevision &+= 1
        tileFrames.forgetFrames()
    }

    /// The selection (or the item being restored) stays where it still shows, else falls to the
    /// item now at `index`; a hover on an item that went goes too.
    private func reselect(falling index: Int) {
        let keep = restoringID ?? selectedID
        let retained = keep.flatMap { id in filtered.first { $0.id == id }?.id }
        selectedID = retained ?? (filtered.isEmpty ? nil : filtered[min(index, filtered.count - 1)].id)
        if let hoveredID, !filtered.contains(where: { $0.id == hoveredID }) { self.hoveredID = nil }
    }

    /// After a publication: a restore is over once its item shows or the folder is read, and a
    /// preview whose item changed stops.
    private func settlePublication() {
        if selectedID == restoringID || !loading { restoringID = nil }
        if let playing = preview.item, lookup[playing.id] != playing { preview.stop(owner: self) }
    }

    /// The stage follows the new list: it closes when its item went, a slideshow refreshes when
    /// its item left the deck, and otherwise the deck follows (from the start when the selection
    /// changed).
    private func followStage(from original: MediaItem?) {
        guard onStage else { return }
        if selected == nil { closeStage() }
        else if let slideshow, !stageItems.contains(where: { $0.id == selectedID }) { slideshow.refresh() }
        else {
            syncStage(reset: original != selected)
            if original != selected { slideshow?.configure() }
        }
    }

    /// An item opened while its section sorted opens now, on that section's deck, with the
    /// steps and full screen asked for meanwhile; one missing from it is let go.
    private func openPending() {
        guard let open = pendingOpen else { return }
        cancelOpening()
        guard filtered.contains(where: { $0.id == open.id }), let item = lookup[open.id] else { return }
        show(item)
        if open.steps != 0 { step(open.steps) }
        if open.fullScreen { enterFullScreen() }
    }

    /// A file opened from outside, once a publication has it: however long indexing took, it
    /// starts in the deck.
    private func openRequested(in source: Source) {
        guard let requested, let item = source.items.first(where: { $0.urls.map(\.path).contains(requested.path) }) else { return }
        self.requested = nil
        leaveFullScreen()
        activate(item)
    }

    /// A section other than the one showing (a running show's, when All has folded into
    /// Gallery) in the order showing: its members where they stand in the list shown, any others
    /// after them in folder order. Two linear passes over lists already in order, never a sort
    /// on the main actor.
    func ordered(_ scope: Filter) -> [MediaItem] {
        if let cached = scopedOrder, cached.revision == contentRevision, cached.scope == scope { return cached.items }
        var list = filtered.filter { scope.includes($0) }
        let shown = Set(list.lazy.map(\.id))
        list.append(contentsOf: items.lazy.filter { scope.includes($0) && !shown.contains($0.id) })
        scopedOrder = (contentRevision, scope, list)
        return list
    }

    /// The user's choice of section (dock, menu, ⌘1–7), or a pin.
    func setFilter(_ value: Filter) {
        guard visible(value) else { return }
        // An explicit section supersedes an item still opening.
        cancelOpening()
        let changing = value != filter
        let other = value != requestedFilter
        // Leaving the section showing cleans up first, before any sort can commit the new one.
        if changing {
            if onStage { closeStage() }
            preview.stop(owner: self)
            restoringID = nil
            queuedShow?.cancel()
            filterChange = .now
            hoveredID = nil
        }
        requestedFilter = value
        // The section shows, with its list, once sorted; a sort under way for another section
        // (even when this is the one showing) is asked again, once, for this one. The same
        // request again changes nothing.
        if changing || (arranging && other) { rearrange() }
    }

    func select(_ item: MediaItem, scroll: Bool = false) {
        restoringID = nil
        selectedID = item.id
        if scroll { gallery?.reveal(item.id) }
    }

    func move(_ delta: Int) {
        guard !filtered.isEmpty else { return }
        let index = filtered.firstIndex { $0.id == selectedID } ?? 0
        select(filtered[min(max(0, index + delta), filtered.count - 1)], scroll: true)
    }

    func vertical(_ direction: Int) {
        guard let id = selectedID, let here = frames[id] else { move(direction * columns); return }
        let options = frames.filter { other, frame in
            other != id && abs(frame.midX - here.midX) < here.width * 0.6 &&
            (frame.midY - here.midY) * CGFloat(direction) > 0
        }
        if let match = options.min(by: { abs($0.value.midY - here.midY) < abs($1.value.midY - here.midY) }),
           let next = filtered.first(where: { $0.id == match.key }) {
            select(next, scroll: true)
        } else { move(direction * columns) }
    }

    func activate(_ item: MediaItem) {
        queuedShow?.cancel()
        if slideshow != nil { endSlideshow() }
        pin(item)
        // The pin can commit a pending publication at once: go by the item as it now is, and not
        // at all if it went (the selection stays what the commit left).
        guard let current = lookup[item.id] else {
            cancelOpening()
            return
        }
        if failed(current) {
            if !onStage { select(current) }
            openWith(current)
            return
        }
        reach(current)
    }

    enum Reach { case shown, queued, gone }

    /// Opens an item just pinned, against the list as it is after the pin (which can commit a
    /// pending publication at once): on stage if the section showing has it, queued if that
    /// section is still sorting (it opens on its own deck when the sort lands, with any steps
    /// taken meanwhile), or not at all if a publication has taken it away.
    @discardableResult func reach(_ item: MediaItem) -> Reach {
        cancelOpening()
        if filtered.contains(where: { $0.id == item.id }), let current = lookup[item.id] {
            show(current)
            return .shown
        }
        guard arranging else { return .gone }
        selectedID = item.id
        pendingOpen = PendingOpen(id: item.id)
        return .queued
    }

    func receive(_ request: OpenRequest) {
        #if DEBUG
        SnapshotHarness.protect(request.folder)
        #endif
        if request.file != nil {
            queuedShow?.cancel()
            if slideshow != nil { endSlideshow() }
            // A file opened from Finder or a drop starts in the deck, not full screen.
            leaveFullScreen()
        }
        requested = request.file
        if folder?.path == request.folder.path && error == nil {
            if let url = requested, let item = items.first(where: { $0.urls.map(\.path).contains(url.path) }) {
                requested = nil
                activate(item)
            }
            return
        }
        folder = request.folder
        access = preferences.access(to: request.folder)
        // Each folder reopens in the order last chosen for it; a new one by Date, oldest first.
        savedSort = preferences.sort(for: request.folder) ?? .standard
        setValue?(folder)
        window?.title = request.folder.lastPathComponent
        start()
    }

    func toggleSubfolders() {
        recursive.toggle()
        start()
    }

    func start() {
        guard let folder else { return }
        leaveFullScreen()
        stop()
        restoringID = selectedID
        openedAt = .now
        hasPreview = false
        skippedFolders = 0
        let token = generation
        error = nil
        refused = nil
        loading = true
        // A fresh read begins after any delete: it needs no deleted item kept out.
        trashed = [:]
        unsettled = []
        let index = FolderIndex(folder)
        observation = Task { [weak self, recursive] in
            do {
                await ThumbnailDisk.shared.protect(folder)
                try await index.observe(recursive: recursive) { [weak self] batch in
                    let source = Source(batch)
                    await self?.publish(source, token: token, final: false)
                } update: { [weak self] items, delta in
                    let source = Source(items)
                    await self?.publish(source, token: token, final: true, skipped: index.skippedFolders,
                                        unsettled: delta.unsettled)
                }
            } catch {
                guard let self, generation == token, !Task.isCancelled else { return }
                self.error = error as? FolderError ?? .unreadable
                if self.error == .denied { self.refused = folder }
                self.folder = nil
                self.access = nil
                self.setValue?(nil)
                self.requested = nil
                self.loading = false
                self.replace([])
            }
        }
    }

    private func publish(_ source: Source, token: UUID, final: Bool, skipped: Int = 0, unsettled: Set<String> = []) {
        guard generation == token else { return }
        if final { adoptUnsettled(unsettled) }
        let items = source.items
        let first = loading
        if final { loading = false; skippedFolders = skipped }
        // A later rescan's newcomers arrive in depth, when its list shows.
        replace(source, arrival: !first && final)
        if first && final, let folder { preferences.remember(folder) }
        if final {
            prefetch?.cancel()
            if items.count <= 256 {
                prefetch = Task(priority: .utility) { [openedAt] in
                    await thumbnails.prefetch(items)
                    #if DEBUG
                    if !Task.isCancelled && Launch.snapshots != nil { print("All thumbnails", openedAt.duration(to: .now)) }
                    #endif
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        settling = false
        // Work for the folder or settings being left never lands.
        arranger.cancel()
        pending = nil
        cancelOpening()
        afterCommit = []
        regroup.cancel()
        queuedShow?.cancel()
        prefetch?.cancel()
        preview.stop(owner: self)
        observation?.cancel()
        observation = nil
        closeStage()
    }
}

extension ViewerModel {
    /// The pointer entering or leaving a tile: it lifts and lights the backdrop, and a video
    /// previews. Mid-scroll nothing changes until the gallery is still again.
    func hover(_ item: MediaItem, inside: Bool) {
        guard !scrolling else { return }
        if inside {
            hoveringCover = false
            hoveredID = item.id
        } else if hoveredID == item.id, !hoveringCover {
            hoveredID = nil
        }
        // Videos preview on the whole tile; Live Photos only on their badge.
        if inside, item.kind == .video, !failed(item) { preview.start(item, owner: self) }
        if !inside { preview.stop(owner: self, item: item) }
    }

    /// The pointer entering or leaving the folder's cover: it lights the backdrop as a tile does,
    /// and never previews. Mid-scroll nothing changes until the gallery is still again.
    func hoverCover(_ item: MediaItem, inside: Bool) {
        guard !scrolling else { return }
        if inside {
            hoveringCover = true
            hoveredID = item.id
        } else if hoveredID == item.id, hoveringCover {
            hoveredID = nil
        }
    }

    /// The gallery moved: hover holds until it has been still a while, then follows the pointer.
    func scrolled() {
        lastScroll = .now
        guard !scrolling else { return }
        scrolling = true
        preview.stop(owner: self)
        Task { [weak self] in
            while let self, self.lastScroll.duration(to: .now) < .milliseconds(150) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self else { return }
            scrolling = false
            // What the pointer is on, told apart by kind as well as item: a video's cover and its
            // own tile are the same item, and only the tile previews.
            #if DEBUG
            let under = underPointerOverride.map { $0() } ?? gallery?.underPointer()
            #else
            let under = gallery?.underPointer()
            #endif
            if hoveredID == under?.id && hoveringCover == (under?.cover ?? false) {
                if let under, !under.cover, let item = lookup[under.id], item.kind == .video, !failed(item) {
                    preview.start(item, owner: self)
                }
                return
            }
            if let left = hoveredID.flatMap({ lookup[$0] }), !hoveringCover {
                hover(left, inside: false)
            } else {
                hoveredID = nil
            }
            guard let under, let item = lookup[under.id] else { return }
            if under.cover { hoverCover(item, inside: true) } else { hover(item, inside: true) }
        }
    }
}

/// Which tile is hovered, one observable slot a tile, so a tile redraws only for its own.
@MainActor private final class HoverSlots {
    @MainActor @Observable final class Slot {
        var on = false
    }

    private var slots: [String: Slot] = [:]

    subscript(_ id: String) -> Bool { slot(id).on }

    func move(from old: String?, to new: String?) {
        if let old { slots[old]?.on = false }
        if let new { slot(new).on = true }
    }

    private func slot(_ id: String) -> Slot {
        if let slot = slots[id] { return slot }
        let slot = Slot()
        slots[id] = slot
        return slot
    }
}


extension ViewerModel {
    /// The folder's cover: its first photograph that opens.
    var cover: MediaItem? {
        items.first { ($0.kind == .still || $0.kind == .live) && !failed($0) } ?? items.first { !failed($0) }
    }
}
