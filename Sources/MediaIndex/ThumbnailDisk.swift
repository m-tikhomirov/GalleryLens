import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public actor ThumbnailDisk {
    /// The app's cache. Checks can point it elsewhere (`GALLERYLENS_CACHE`, debug builds only), so
    /// cold and warm runs never touch the user's own cache.
    public static let shared: ThumbnailDisk = {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["GALLERYLENS_CACHE"] {
            return ThumbnailDisk(directory: URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        return ThumbnailDisk(directory: URL.cachesDirectory.appending(path: "com.mtikhomirov.gallerylens/Thumbnails", directoryHint: .isDirectory))
    }()

    private struct Record {
        let bytes: Int
        var older: String?
        var newer: String?
    }
    private var records = [String: Record]()
    private var oldest: String?
    private var newest: String?
    private var total = 0
    private var indexed = false
    private var protected = false
    private let directory: URL
    private let budget: Int
    private let files = FileManager.default
    public init(directory: URL, budget: Int = 1_000_000_000) {
        self.directory = directory
        self.budget = budget
    }

    // A user may even browse Library/Caches. Do not create or touch entries under an open input.
    public func protect(_ input: URL) {
        let root = input.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        let location = directory.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        if location.starts(with: root) || root.starts(with: location) { protected = true }
    }

    /// Bumped whenever a record's layout changes, so old records are never misread.
    static let version = "2"

    static func name(_ key: ThumbnailKey) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let digest = SHA256.hash(data: Data(version.utf8) + ((try? encoder.encode(key)) ?? Data()))
        return digest.map { String(format: "%02x", $0) }.joined() + ".thumb"
    }

    private func prepare() {
        guard !indexed, !protected else { return }
        indexed = true
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        let urls = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        var entries = [(name: String, date: Date, bytes: Int)]()
        for url in urls ?? [] where url.pathExtension == "thumb" {
            let name = url.lastPathComponent
            guard name.count == 70, name.prefix(64).allSatisfy(\.isHexDigit),
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize else { continue }
            entries.append((name, values.contentModificationDate ?? .distantPast, size))
        }
        // Recover recency once per launch. Hits and writes maintain the order
        // in memory so a full cache only visits the files it actually evicts.
        entries.sort { $0.date < $1.date }
        for entry in entries { append(entry.name, bytes: entry.bytes) }
        trim()
    }

    private func append(_ name: String, bytes: Int) {
        records[name] = Record(bytes: bytes, older: newest, newer: nil)
        if let newest { records[newest]?.newer = name } else { oldest = name }
        newest = name
        total += bytes
    }

    private func forget(_ name: String) {
        guard let record = records.removeValue(forKey: name) else { return }
        if let older = record.older { records[older]?.newer = record.newer } else { oldest = record.newer }
        if let newer = record.newer { records[newer]?.older = record.older } else { newest = record.older }
        total -= record.bytes
    }

    public var usage: Int { prepare(); return total }

    public func clear() {
        guard !protected else { return }
        prepare()
        for name in Array(records.keys) { remove(name) }
    }

    private func remove(_ name: String) {
        let url = directory.appending(path: name)
        // unlink cannot recursively delete a directory, even if the entry was replaced.
        if unlink(url.path) == 0 || errno == ENOENT {
            forget(name)
        }
    }

    private func trim() {
        var candidate = oldest
        while total > budget, let name = candidate {
            // Advance even when a file cannot be unlinked.
            candidate = records[name]?.newer
            remove(name)
        }
    }

    func read(_ key: ThumbnailKey) -> Data? {
        guard !protected else { return nil }
        prepare()
        let name = Self.name(key)
        guard let record = records[name] else { return nil }
        let url = directory.appending(path: name)
        guard let data = try? Data(contentsOf: url), data.count > 16 else { remove(name); return nil }
        let date = Date.now
        if newest != name {
            forget(name)
            append(name, bytes: record.bytes)
        }
        try? files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return data
    }

    func write(_ data: Data, for key: ThumbnailKey) {
        // Runs in the caller's task: a load given up while this waited its turn writes nothing,
        // so it can't overwrite the one that replaced it.
        guard !Task.isCancelled, !protected, data.count <= budget else { return }
        prepare()
        let name = Self.name(key)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appending(path: name), options: .atomic)
            forget(name)
            append(name, bytes: data.count)
            trim()
        } catch { /* A missing or read-only cache must never prevent viewing. */ }
    }
}

extension Thumbnail {
    @concurrent func serialized() async -> Data? {
        autoreleasepool {
            let output = NSMutableData()
            let alpha = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
            let type = alpha ? UTType.png : UTType.jpeg
            guard let dest = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { return nil }
            // Four palette colours, then whether this is a picture, content or an icon.
            return colors.withUnsafeBytes { Data($0) } + Data([representation.rawValue]) + (output as Data)
        }
    }

    @concurrent static func restore(_ data: Data, edge: Int) async -> Thumbnail? {
        autoreleasepool {
            guard data.count > 17, let representation = Representation(rawValue: data[data.startIndex + 16]),
                  let source = CGImageSourceCreateWithData(data.dropFirst(17) as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let width = properties["PixelWidth"] as? Int, let height = properties["PixelHeight"] as? Int,
                  width <= edge, height <= edge,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { return nil }
            let palette = data.withUnsafeBytes { bytes in
                (0..<4).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
            }
            return Thumbnail(image: image, colors: palette, representation: representation)
        }
    }
}
