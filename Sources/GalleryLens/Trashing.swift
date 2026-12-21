import Darwin
import Foundation
import MediaIndex

/// How Delete reaches the disk. Tests put their own in its place.
struct Trashing {
    /// Moves a file to the Trash, returning where it went.
    var move: (URL) throws -> URL? = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }
    /// Puts a file back from the Trash to where it was.
    var restore: (_ from: URL, _ to: URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    /// Whether the file at a stamp's path is still the one indexed: the same inode and kind
    /// (a package or a plain file), as the directory scan read them.
    var matches: (FileStamp) -> Bool = Trashing.indexed

    static func indexed(_ stamp: FileStamp) -> Bool {
        var info = stat()
        guard lstat(stamp.url.path, &info) == 0, UInt64(info.st_ino) == stamp.inode else { return false }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: return stamp.isPackage
        case S_IFREG: return !stamp.isPackage
        default: return false
        }
    }
}
