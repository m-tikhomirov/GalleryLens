import CryptoKit
import Foundation

enum Directory {
    /// Children walked before a document package's revision is called unknown.
    static let packageCap = 2_000

    static func list(_ root: URL, recursive: Bool, skipped: (URL) -> Void = { _ in }) throws -> [FileStamp] {
        guard root.isFileURL else { throw FolderError.notFolder }
        var status = stat()
        // A package is a file, even when it's handed over as the folder to read.
        if stat(root.path, &status) == 0, status.st_mode & S_IFMT != S_IFDIR || Classifier.isPackage(root) {
            throw FolderError.notFolder
        }
        var files = [FileStamp]()
        var folders = [root]
        while let folder = folders.popLast() {
            if folder != root && access(folder.path, R_OK | X_OK) != 0 {
                skipped(folder)
                continue
            }
            let urls: [URL]
            do {
                urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey],
                                                                   options: .skipsHiddenFiles)
            } catch let error as CocoaError {
                if folder != root { skipped(folder); continue }
                switch error.code {
                case .fileNoSuchFile, .fileReadNoSuchFile: throw FolderError.missing
                case .fileReadNoPermission: throw FolderError.denied
                default: throw FolderError.unreadable
                }
            }
            for entry in urls {
                // FileManager can expand /var to /private/var even after resolving the root.
                let url = folder.appending(component: entry.lastPathComponent, directoryHint: entry.hasDirectoryPath ? .isDirectory : .notDirectory)
                try Task.checkCancellation()
                var info = stat()
                if lstat(url.path, &info) != 0 {
                    switch errno {
                    case ENOENT: continue
                    case EACCES, EPERM: throw FolderError.denied
                    default: throw FolderError.unreadable
                    }
                }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    // Finder presents packages as a single file: an item in either scan mode.
                    // Only document packages are walked, for their revision; library internals
                    // never are.
                    if Classifier.isPackage(entry) {
                        files.append(package(url, info, added: arrival(entry)))
                    } else if recursive {
                        folders.append(url)
                    }
                case S_IFREG where url.pathExtension.lowercased() != "aae":
                    files.append(FileStamp(url: url, size: info.st_size, modified: date(info.st_mtimespec),
                                           created: info.st_birthtimespec.tv_sec > 0 ? date(info.st_birthtimespec) : nil,
                                           inode: info.st_ino, readable: access(url.path, R_OK) == 0,
                                           changed: date(info.st_ctimespec), added: arrival(entry)))
                default: continue
                }
            }
        }
        return files.sorted { $0.url.path < $1.url.path }
    }

    private static func date(_ t: timespec) -> Date { Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9) }

    /// The date the file was added to its folder (prefetched with the listing), where the volume
    /// keeps one.
    static func arrival(_ entry: URL) -> Date? {
        (try? entry.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    static func package(_ url: URL, _ info: stat, added: Date? = nil) -> FileStamp {
        let document = Classifier.walkable(url)
        let contents = document ? fingerprint(url) : nil
        return FileStamp(url: url, size: contents?.size ?? Int64(info.st_size), modified: date(info.st_mtimespec),
                         created: info.st_birthtimespec.tv_sec > 0 ? date(info.st_birthtimespec) : nil,
                         inode: info.st_ino, readable: access(url.path, R_OK | X_OK) == 0,
                         changed: date(info.st_ctimespec), isPackage: true, revision: contents?.revision,
                         opaque: !document, added: added)
    }

    /// Every child's relative path, size, modification time and inode, hashed: an edit inside
    /// changes it even when the package's own dates don't. A package nested inside (an
    /// attachment bundle) is stamped but never entered. Nil past the cap, or when any entry
    /// can't be read: a partial fingerprint would be trusted wrongly. `visit` sees each entry
    /// actually examined, for tests.
    static func fingerprint(_ url: URL, visit: (String) -> Void = { _ in }) -> (revision: String, size: Int64)? {
        final class Trouble: @unchecked Sendable { var seen = false }
        let trouble = Trouble()
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isPackageKey], options: [],
                                                        errorHandler: { _, _ in trouble.seen = true; return false }) else { return nil }
        let root = url.standardizedFileURL.path.count + 1
        var hasher = SHA256()
        var total: Int64 = 0
        var count = 0
        while let child = walk.nextObject() as? URL {
            count += 1
            if count > packageCap { return nil }
            let relative = String(child.standardizedFileURL.path.dropFirst(root))
            visit(relative)
            var info = stat()
            guard lstat(child.path, &info) == 0 else { return nil }
            if info.st_mode & S_IFMT == S_IFDIR, Classifier.isPackage(child) { walk.skipDescendants() }
            if info.st_mode & S_IFMT == S_IFREG { total += info.st_size }
            hasher.update(data: Data("\(relative)|\(info.st_size)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_ino)\n".utf8))
        }
        // An entry the walk couldn't read leaves the fingerprint partial: unknown, not trusted.
        if trouble.seen { return nil }
        return (hasher.finalize().prefix(16).map { String(format: "%02x", $0) }.joined(), total)
    }
}
