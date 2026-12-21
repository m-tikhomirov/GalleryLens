import Foundation

/// Reading a folder again in a later launch. Sandboxed, as the App Store build is, the app may
/// read a folder only while the person's choice of it lasts: chosen in the open panel, dropped,
/// or opened from Finder. A security-scoped bookmark carries that choice across launches, and a
/// window holds the access it gives for as long as it shows the folder.
enum FolderAccess {
    /// Whether this build runs in the App Sandbox.
    static let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    /// A bookmark that reopens `folder` in a later launch, for reading and for moving what the
    /// person deletes to the Trash; nil if the app can't reach the folder now.
    static func bookmark(_ folder: URL) -> Data? {
        try? folder.bookmarkData(options: [.withSecurityScope])
    }

    /// The folder a bookmark names, wherever it has moved, and whether the bookmark should be
    /// made again; nil if the folder is gone or its volume away. A plain bookmark, as builds
    /// before the sandbox kept, still resolves, without access.
    static func resolve(_ bookmark: Data) -> (url: URL, stale: Bool)? {
        var stale = false
        for scope: URL.BookmarkResolutionOptions in [.withSecurityScope, []] {
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: scope.union([.withoutUI, .withoutMounting]),
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            // A bookmark falls back on its path: with another drive mounted where its own was, it
            // finds that drive's folder of the same name, which isn't its folder.
            let recorded = URL.resourceValues(forKeys: [.volumeUUIDStringKey], fromBookmarkData: bookmark)?.volumeUUIDString
            let found = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
            if let recorded, let found, recorded != found { return nil }
            return (url, stale)
        }
        return nil
    }

    /// Whether a bookmark that won't resolve may name a folder on a volume that isn't mounted
    /// now (a drive unplugged, a server away) rather than one that's gone: no volume mounted has
    /// the UUID it records, wherever another may be mounted in its place. One that records no
    /// UUID can't be told apart, and counts as away.
    static func away(_ bookmark: Data) -> Bool {
        guard let uuid = URL.resourceValues(forKeys: [.volumeUUIDStringKey], fromBookmarkData: bookmark)?.volumeUUIDString else {
            return true
        }
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey]) ?? []
        return !mounted.contains { (try? $0.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString == uuid }
    }

    /// The path a bookmark recorded for its folder, without resolving it.
    static func path(of bookmark: Data) -> String? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path
    }

    /// A stale bookmark's replacement, made while its own access is held.
    static func renew(_ folder: URL) -> Data? {
        withExtendedLifetime(Grant(folder)) { bookmark(folder) }
    }

    /// Access to a folder resolved from a bookmark, held until the grant goes.
    final class Grant {
        let folder: URL
        init?(_ folder: URL) {
            guard folder.startAccessingSecurityScopedResource() else { return nil }
            self.folder = folder
        }
        deinit { folder.stopAccessingSecurityScopedResource() }
    }
}
