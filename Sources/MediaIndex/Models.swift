import Foundation

/// What an item is, from its declared type. A photo or movie that can't be read keeps its
/// kind and carries a `failure`; only a file no family claims is `other`.
public enum Kind: String, Codable, Sendable { case still, live, video, audio, document, other }
public enum Pairing: String, Codable, Sendable { case identifier, basename }
public enum DateSource: String, Codable, Sendable { case exif, quickTime, creation, modification }

public struct Capture: Codable, Hashable, Sendable {
    public let date: Date
    public let offset: Int
    public let source: DateSource
    public var zone: TimeZone { TimeZone(secondsFromGMT: offset) ?? .gmt }
    public let day: String

    public init(_ date: Date, zone: TimeZone, source: DateSource) {
        self.date = date
        self.offset = zone.secondsFromGMT(for: date)
        self.source = source
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        day = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func parse(_ value: String?, offset: String? = nil, source: DateSource, zone: TimeZone) -> Capture? {
        guard var value else { return nil }
        if source != .exif {
            // Tags often stop at the day ("2024-10-19") or the minute. A day alone is that day,
            // at noon in the folder's zone, so no shift of zone carries it into the next.
            if value.count == 10 { value += "T12:00:00" }
            else if value.count >= 16, value.dropFirst(16).first != ":" {
                value.insert(contentsOf: ":00", at: value.index(value.startIndex, offsetBy: 16))
            }
        }
        guard value.count >= 19 else { return nil }
        let suffix = offset ?? String(value.dropFirst(19).drop(while: { ".0123456789".contains($0) }))
        let tz = suffix.isEmpty ? zone : (TimeZone(identifier: "GMT" + suffix) ?? (suffix == "Z" ? .gmt : zone))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = tz
        f.dateFormat = source == .exif ? "yyyy:MM:dd HH:mm:ss" : "yyyy-MM-dd'T'HH:mm:ss"
        guard let date = f.date(from: String(value.prefix(19))) else { return nil }
        let digits = value.dropFirst(19).dropFirst().prefix(while: { $0.isNumber })
        let fraction = value.dropFirst(19).first == "." ? Double("0." + digits) ?? 0 : 0
        return Capture(date.addingTimeInterval(fraction), zone: tz, source: source)
    }
}

public struct Coordinates: Codable, Hashable, Sendable {
    public let latitude, longitude: Double
    public init(_ latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct FileStamp: Hashable, Codable, Sendable {
    public let url: URL
    public let size: Int64
    public let modified: Date?
    public let created: Date?
    public let inode: UInt64
    public let readable: Bool
    public let changed: Date?
    /// A document package (Pages, Keynote, RTFD…): one item, never a folder to enter.
    public let isPackage: Bool
    /// A package's contents fingerprint, since its own dates don't change when a file inside
    /// it does. Nil when the package was too large to walk.
    public let revision: String?
    /// For a package of unknown revision: unique per completed rescan, so it's read again
    /// every time rather than trusted.
    public private(set) var refresh: String?
    /// An app, a library or another bundle that isn't a document: never walked, stamped by
    /// its root alone.
    public let opaque: Bool
    /// When the file arrived in its folder, where the volume records it.
    public let added: Date?

    public init(url: URL, size: Int64, modified: Date?, created: Date?, inode: UInt64,
                readable: Bool = true, changed: Date? = nil, isPackage: Bool = false, revision: String? = nil,
                opaque: Bool = false, added: Date? = nil) {
        self.url = url
        self.size = size
        self.modified = modified
        self.created = created
        self.inode = inode
        self.readable = readable
        self.changed = changed
        self.isPackage = isPackage
        self.revision = revision
        self.opaque = opaque
        self.added = added
    }

    /// Plain files, opaque packages (only their type icon is shown) and document packages
    /// whose contents were fingerprinted can be trusted by stamp: cached on disk and reused
    /// between scans.
    public var cacheable: Bool { !isPackage || opaque || revision != nil }
    /// A package's own size says nothing; only a walked one has a total.
    public var sizeKnown: Bool { !isPackage || revision != nil }

    func refreshed(_ token: String) -> FileStamp {
        var copy = self
        copy.refresh = token
        return copy
    }

    /// The same file as listed, whatever rescan last re-read it.
    public func sameFile(as other: FileStamp) -> Bool {
        var a = self, b = other
        (a.refresh, b.refresh) = (nil, nil)
        return a == b
    }

    func fallback(zone: TimeZone) -> Capture? {
        if let created { return Capture(created, zone: zone, source: .creation) }
        return modified.map { Capture($0, zone: zone, source: .modification) }
    }
}

public struct Metadata: Hashable, Codable, Sendable {
    public var kind: Kind
    public var width = 0, height = 0
    public var rotated = false, hdr = false, depth = false
    public var duration: Double?
    public var capture: Capture?
    public var identifier, camera, lens: String?
    public var aperture, exposure, iso: Double?
    public var coordinates: Coordinates?
    public var failure: String?
    /// Documents and music.
    public var pages: Int?
    public var title, author, artist, album: String?
    /// The type's own name, such as "PDF document".
    public var kindName: String?
    public var artwork = false
    public init(kind: Kind) { self.kind = kind }
}

public struct MediaFile: Hashable, Codable, Sendable {
    public let stamp: FileStamp
    public var metadata: Metadata
    public var url: URL { stamp.url }
    public init(stamp: FileStamp, metadata: Metadata) {
        self.stamp = stamp
        self.metadata = metadata
    }
}

public struct MediaItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let primary: MediaFile
    public let motion: MediaFile?
    public let pairing: Pairing?
    public var kind: Kind { motion == nil ? primary.metadata.kind : .live }
    public var metadata: Metadata { primary.metadata }
    public var url: URL { primary.url }
    public var urls: [URL] { [url] + (motion.map { [$0.url] } ?? []) }
    /// Its files' stamps: the still, then the motion clip.
    public var stamps: [FileStamp] { [primary.stamp] + (motion.map { [$0.stamp] } ?? []) }
    public var subfolder: String { id.split(separator: "/").dropLast().joined(separator: "/") }
    public var name: String { url.lastPathComponent }
    /// The day of everything with no capture date: a section of its own, last either way.
    public static let undatedDay = "Undated"
    public var day: String { metadata.capture?.day ?? Self.undatedDay }
    public var aspect: Double { metadata.width > 0 && metadata.height > 0 ? Double(metadata.width) / Double(metadata.height) : 1 }
    public var size: Int64 { primary.stamp.size + (motion?.stamp.size ?? 0) }

    public init(id: String, primary: MediaFile, motion: MediaFile? = nil, pairing: Pairing? = nil) {
        self.id = id
        self.primary = primary
        self.motion = motion
        self.pairing = pairing
    }
}

public struct IndexDelta: Sendable {
    public let added, removed, changed: Set<String>
    /// The directories where a file was still changing when this list was taken (being copied in,
    /// say): a Live Photo there may not be paired yet. Empty once everything has settled.
    public var unsettled: Set<String> = []
    public init(previous: [MediaItem], current: [MediaItem]) {
        let old = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        let now = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        added = Set(now.keys).subtracting(old.keys)
        removed = Set(old.keys).subtracting(now.keys)
        changed = Set(now.keys.filter { old[$0] != nil && now[$0] != old[$0] })
    }
}

public enum FolderError: String, Error, LocalizedError, Sendable {
    case denied, missing, unreadable, notFolder
    public var errorDescription: String? { rawValue }
}
