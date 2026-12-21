import Foundation

public actor FolderIndex {
    public typealias Reader = @Sendable (FileStamp, TimeZone) async -> Metadata
    public typealias List = @Sendable (URL, Bool) throws -> [FileStamp]
    public typealias Progress = @Sendable ([MediaItem]) async -> Void

    public let root: URL
    private let zone: TimeZone
    public private(set) var skippedFolders = 0
    private let enumerate: List?
    private let read: Reader
    private var previous = [FileStamp: MediaFile]()
    /// Makes an unknown-revision package's refresh token unique across indexes and launches.
    private let instance = UUID().uuidString
    private var rescans = 0

    public init(_ root: URL, zone: TimeZone = .current, list: List? = nil, read: Reader? = nil) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        self.zone = zone
        self.enumerate = list
        self.read = read ?? MetadataReader.read
    }

    private func list(_ root: URL, _ recursive: Bool) throws -> [FileStamp] {
        skippedFolders = 0
        if let enumerate { return try enumerate(root, recursive) }
        return try Directory.list(root, recursive: recursive) { _ in skippedFolders += 1 }
    }

    public func scan(recursive: Bool = false, progress: Progress? = nil) async throws -> [MediaItem] {
        try await index(list(root, recursive), progress: progress)
    }

    private func index(_ entries: [FileStamp], keeping: Set<URL> = [], progress: Progress?) async throws -> [MediaItem] {
        // A document package too large to fingerprint can't be trusted by its stamp: read it
        // again on every completed rescan. One still changing keeps its last reading, stamp and
        // all, until two samples agree.
        rescans += 1
        let token = "\(instance)-\(rescans)"
        let entries = entries.map { $0.cacheable || keeping.contains($0.url) ? $0 : $0.refreshed(token) }
        // Permission changes need not affect a file's size or modification date.
        let trusted = previous.filter { keeping.contains($0.key.url) || $0.value.metadata.failure == nil }
        var files = entries.compactMap { trusted[$0] }
        var pending = entries.filter { trusted[$0] == nil }
        var possibleStills = Set<URL>()
        if progress != nil && entries.count > 256 {
            for stamp in pending where Classifier.holdsMovies(stamp) { possibleStills.insert(stamp.url) }
            pending = pending.filter { possibleStills.contains($0.url) } + pending.filter { !possibleStills.contains($0.url) }
        }
        await withTaskGroup(of: MediaFile.self) { group in
            var iterator = pending.makeIterator()
            func schedule() {
                if let stamp = iterator.next() {
                    group.addTask { [read, zone] in
                        var m = await read(stamp, zone)
                        if m.capture == nil { m.capture = stamp.fallback(zone: zone) }
                        return MediaFile(stamp: stamp, metadata: m)
                    }
                }
            }
            for _ in 0..<8 { schedule() }
            var lastProgress = ContinuousClock.now
            while let file = await group.next(), !Task.isCancelled {
                files.append(file)
                possibleStills.remove(file.url)
                schedule()
                // Always show the first batch promptly. Avoid repeated cumulative
                // sorts and layouts when later batches arrive faster than the UI.
                if let progress, entries.count > 256,
                   files.count == 48 || (files.count.isMultiple(of: 512) && files.count < entries.count &&
                                          lastProgress.duration(to: .now) >= .milliseconds(150)) {
                    let batch = files.sorted { $0.url.path < $1.url.path }
                    await progress(PairingEngine.items(batch, root: root, provisional: !possibleStills.isEmpty))
                    lastProgress = .now
                }
            }
            group.cancelAll()
        }
        try Task.checkCancellation()
        previous = Dictionary(uniqueKeysWithValues: files.map { ($0.stamp, $0) })
        return PairingEngine.items(entries.compactMap { previous[$0] }, root: root)
    }

    /// One subscription per folder window. Subscribe before enumeration so no events are lost.
    public func observe(recursive: Bool, progress: Progress? = nil,
                        update: @Sendable ([MediaItem], IndexDelta) async -> Void) async throws {
        let monitor = try FolderMonitor(root)
        defer { monitor.stop() }
        var last = [MediaItem]()
        var lastUnsettled = Set<String>()
        var initial = true
        var skipped = 0
        monitor.retry()
        for await _ in monitor.events {
            if !initial { try await Task.sleep(for: .milliseconds(180)) }
            // A replacement directory at the same path is a different document. Stop
            // rather than watch a stale descriptor or silently switch to unrelated files.
            try monitor.validateRoot()
            var a = try list(root, recursive)
            while true {
                try await Task.sleep(for: .milliseconds(initial ? 250 : 350))
                try monitor.validateRoot()
                let b = try list(root, recursive)
                let before = Set(a)
                let growing = b.filter { !before.contains($0) }
                let old = Dictionary(uniqueKeysWithValues: previous.keys.map { ($0.url, $0) })
                // A newly settled movie could belong to any unfinished photo (even a renamed one).
                // Only a file that may be a still holds movies back; a changing document doesn't.
                let waitingForPhoto = growing.contains { Classifier.holdsMovies($0) }
                var keeping = Set<URL>()
                let stable = b.compactMap { stamp -> FileStamp? in
                    let movie = Classifier.family(stamp.url, isPackage: stamp.isPackage, probe: false) == .movie
                    if !before.contains(stamp) || (waitingForPhoto && movie) {
                        keeping.insert(stamp.url)
                        return old[stamp.url]
                    }
                    // A package too large to fingerprint is read again once per completed
                    // rescan, not on every sample while something else is still arriving, as
                    // long as it is the same package as listed: a replacement goes through.
                    if !growing.isEmpty, !stamp.cacheable, let previous = old[stamp.url], previous.sameFile(as: stamp) {
                        keeping.insert(stamp.url)
                        return previous
                    }
                    return stamp
                }
                let next = try await index(stable, keeping: keeping, progress: initial ? progress : nil)
                try monitor.validateRoot()
                // Where something is still changing is news too, even when the list isn't.
                let unsettled = Set(growing.map { $0.url.deletingLastPathComponent().path })
                if initial || last != next || skipped != skippedFolders || unsettled != lastUnsettled {
                    skipped = skippedFolders
                    var delta = IndexDelta(previous: last, current: next)
                    delta.unsettled = unsettled
                    await update(next, delta)
                    last = next
                    lastUnsettled = unsettled
                    initial = false
                }
                if growing.isEmpty { break }
                a = b
            }
        }
    }
}
