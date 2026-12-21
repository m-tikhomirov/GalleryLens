import AppKit
import Observation
import MediaIndex

enum Appearance: String, CaseIterable { case system, light, dark }
enum VideoPolicy: String, CaseIterable { case play, firstTen, skip }

@MainActor @Observable final class Preferences {
    static let shared = Preferences()
    @ObservationIgnored let defaults: UserDefaults
    var appearance: Appearance { didSet { save(.appearance, appearance.rawValue); apply() } }
    var hdr: Bool { didSet { save(.hdr, hdr) } }
    var sound: Bool { didSet { save(.sound, sound) } }
    var info: Bool { didSet { save(.info, info) } }
    var interval: Int { didSet { save(.interval, interval) } }
    var videos: VideoPolicy { didSet { save(.videos, videos.rawValue) } }
    /// The recent folders that are there now, newest first.
    var recents: [URL] { history.compactMap(\.url) }
    /// The ten folders opened last, newest first, each with its bookmark (sandboxed, what lets it
    /// be read in a later launch). A folder on a drive that's away keeps its place, out of the
    /// menu, until the drive is back or ten newer folders push it out.
    private var history: [Recent] = []
    private struct Recent {
        /// Where the folder is; nil while its drive is away.
        let url: URL?
        /// Its identity where it was last found: a folder moved since is matched by its bookmark.
        let identity: String
        let bookmark: Data?
    }
    /// Volumes coming and going, which bring folders back to the menu or take them out.
    @ObservationIgnored private var volumes: [NSObjectProtocol] = []
    /// Each folder's sort order and direction, the most recently set first, for up to 200 folders.
    @ObservationIgnored private var sorts: [SavedSort] = []
    private struct SavedSort: Codable {
        let path: String
        let choice: SortChoice
    }
    private(set) var cacheBytes = 0
    func refreshCache() async { cacheBytes = await ThumbnailDisk.shared.usage }
    func clearCache() async {
        await Thumbnails.shared.cancelSaves()
        await ThumbnailDisk.shared.clear()
        await refreshCache()
    }
    @ObservationIgnored private let ephemeral: Bool
    /// Where each setting is kept in the defaults: the names it has always had.
    private enum Key: String {
        case appearance, hdr, sound, info, interval, videos, sortOrders, bookmarks
    }

    init(defaults: UserDefaults = .standard, ephemeral: Bool = Launch.snapshots != nil) {
        self.defaults = defaults
        self.ephemeral = ephemeral
        let args = CommandLine.arguments
        let override = args.contains("--light") ? "light" : args.contains("--dark") ? "dark" : nil
        appearance = Appearance(rawValue: override ?? ProcessInfo.processInfo.environment["GALLERYLENS_APPEARANCE"]
            ?? defaults.string(forKey: Key.appearance.rawValue) ?? "") ?? .system
        hdr = ephemeral || (defaults.object(forKey: Key.hdr.rawValue) as? Bool ?? true)
        sound = !ephemeral && (defaults.object(forKey: Key.sound.rawValue) as? Bool ?? true)
        info = !ephemeral && defaults.bool(forKey: Key.info.rawValue)
        let seconds = defaults.integer(forKey: Key.interval.rawValue)
        interval = [3,5,10].contains(seconds) ? seconds : 5
        videos = VideoPolicy(rawValue: defaults.string(forKey: Key.videos.rawValue) ?? "") ?? .firstTen
        if !ephemeral {
            sorts = defaults.data(forKey: Key.sortOrders.rawValue).flatMap { try? JSONDecoder().decode([SavedSort].self, from: $0) } ?? []
            var changed = false
            for bookmark in defaults.array(forKey: Key.bookmarks.rawValue) as? [Data] ?? [] {
                guard history.count < 10 else {
                    changed = true
                    break
                }
                guard let (url, stale) = FolderAccess.resolve(bookmark) else {
                    // A folder on a drive that's away keeps its place; a folder gone is let go.
                    if FolderAccess.away(bookmark) {
                        history.append(Recent(url: nil, identity: FolderAccess.path(of: bookmark) ?? "", bookmark: bookmark))
                    } else {
                        changed = true
                    }
                    continue
                }
                let identity = Self.identity(url)
                // A repeat among the folders found; one away is only a path, and never one.
                guard !history.contains(where: { $0.url != nil && $0.identity == identity }) else {
                    changed = true
                    continue
                }
                let fresh = stale ? FolderAccess.renew(url) : nil
                history.append(Recent(url: url, identity: identity, bookmark: fresh ?? bookmark))
                changed = changed || fresh != nil
            }
            // A renewed bookmark is kept now, and a folder gone or repeated is let go.
            if changed { saveBookmarks() }
            let center = NSWorkspace.shared.notificationCenter
            volumes = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }
            }
        }
    }

    private func save(_ key: Key, _ value: Any) {
        if !ephemeral { defaults.set(value, forKey: key.rawValue) }
    }

    func apply() {
        NSApp.appearance = switch appearance {
        case .system: nil
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        }
    }

    func toggleAppearance() {
        appearance = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .light : .dark
    }

    /// The order last chosen for a folder, if any.
    func sort(for folder: URL) -> SortChoice? {
        let path = folder.standardizedFileURL.path
        return sorts.first { $0.path == path }?.choice
    }

    func setSort(_ choice: SortChoice, for folder: URL) {
        let path = folder.standardizedFileURL.path
        sorts = [SavedSort(path: path, choice: choice)] + sorts.filter { $0.path != path }.prefix(199)
        if let data = try? JSONEncoder().encode(sorts) { save(.sortOrders, data) }
    }

    /// Puts a folder first among the recents, with a bookmark made while it's readable. Every
    /// other place is taken as its bookmark finds it now: where its folder is (moved, perhaps),
    /// away while its drive is (out of the menu, keeping its bookmark), or gone. The folder's
    /// own earlier place, and any repeat, give way.
    func remember(_ folder: URL) {
        let identity = Self.identity(folder)
        let current = history.compactMap(Self.current)
        let earlier = current.first { $0.url != nil && $0.identity == identity }
        let bookmark = FolderAccess.bookmark(folder) ?? earlier?.bookmark
        history = [Recent(url: folder, identity: identity, bookmark: bookmark)]
            + Self.distinct(current, besides: identity).prefix(9)
        saveBookmarks()
    }

    /// Every place as its bookmark finds it now, when a volume comes or goes: a drive back
    /// brings its folders back to the menu, one unplugged takes them out.
    func refresh() {
        let current = Self.distinct(history.compactMap(Self.current))
        let dropped = current.count != history.count
        history = current
        if dropped { saveBookmarks() }
    }

    /// The places, with a repeat among the folders found (or of `identity`) let go; places away
    /// are only paths, and are never compared.
    private static func distinct(_ places: [Recent], besides identity: String? = nil) -> [Recent] {
        var found = Set([identity].compactMap { $0 })
        return places.filter { $0.url == nil || found.insert($0.identity).inserted }
    }

    /// A place as its bookmark finds it now; nil if its folder is gone. One without a bookmark
    /// (the harness's) stays as it is.
    private static func current(_ recent: Recent) -> Recent? {
        guard let bookmark = recent.bookmark else { return recent }
        if let (url, _) = FolderAccess.resolve(bookmark) {
            return Recent(url: url, identity: identity(url), bookmark: bookmark)
        }
        return FolderAccess.away(bookmark) ? Recent(url: nil, identity: recent.identity, bookmark: bookmark) : nil
    }

    private func saveBookmarks() {
        save(.bookmarks, history.compactMap(\.bookmark))
    }

    #if DEBUG
    /// Recents to show, without bookmarks: the harness's captures.
    func show(recents folders: [URL]) {
        history = folders.map { Recent(url: $0, identity: Self.identity($0), bookmark: nil) }
    }
    #endif

    /// A folder in one spelling, as an open request has it: a bookmark resolves to /private/tmp/…
    /// where a request says /tmp/….
    private static func identity(_ folder: URL) -> String {
        folder.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Access to `folder` through the bookmark of the recent folder it is or lies in, as each
    /// bookmark finds its folder now (a drive just back included): sandboxed, what lets a folder
    /// opened in an earlier launch be read again. Nil when none covers it.
    func access(to folder: URL) -> FolderAccess.Grant? {
        let path = Self.identity(folder)
        for recent in history {
            guard let bookmark = recent.bookmark, let (url, _) = FolderAccess.resolve(bookmark) else { continue }
            let root = Self.identity(url)
            if path == root || path.hasPrefix(root + "/"), let grant = FolderAccess.Grant(url) { return grant }
        }
        return nil
    }
}
