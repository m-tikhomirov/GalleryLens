import Foundation

enum PairingEngine {
    static func items(_ files: [MediaFile], root: URL, provisional: Bool = false) -> [MediaItem] {
        func key(_ f: MediaFile) -> String {
            f.url.deletingLastPathComponent().path + "/" + f.url.deletingPathExtension().lastPathComponent.lowercased()
        }
        func identifier(_ f: MediaFile) -> String? {
            guard let value = f.metadata.identifier, !value.isEmpty else { return nil }
            return value
        }
        // Only files that read as a photo or a movie pair; a broken one stays on its own.
        let stills = files.filter { $0.metadata.kind == .still && $0.metadata.failure == nil }
        let videos = files.filter { $0.metadata.kind == .video && $0.metadata.failure == nil }
        let ids = Dictionary(grouping: videos, by: identifier)
        let names = Dictionary(grouping: videos, by: key)
        var pairs = [URL: (MediaFile, Pairing)]()
        var used = Set<URL>()
        for still in stills {
            guard let id = identifier(still), let candidates = ids[id] else { continue }
            let available = candidates.filter { !used.contains($0.url) }
            if let video = available.first(where: { key($0) == key(still) }) ?? available.first {
                pairs[still.url] = (video, .identifier)
                used.insert(video.url)
            }
        }
        for still in stills where pairs[still.url] == nil {
            if let video = names[key(still)]?.first(where: {
                !used.contains($0.url) && ($0.metadata.duration ?? .infinity) < 4 &&
                (identifier(still) == nil || identifier($0) == nil)
            }) {
                pairs[still.url] = (video, .basename)
                used.insert(video.url)
            }
        }
        let prefix = root.pathComponents.count
        return files.compactMap { file -> MediaItem? in
            if used.contains(file.url) || (provisional && file.metadata.kind == .video) { return nil }
            let pair = pairs[file.url]
            return MediaItem(id: file.url.pathComponents.dropFirst(prefix).joined(separator: "/"), primary: file, motion: pair?.0, pairing: pair?.1)
        }.sorted {
            let a = $0.metadata.capture?.date ?? .distantFuture, b = $1.metadata.capture?.date ?? .distantFuture
            return a == b ? $0.id < $1.id : a < b
        }
    }
}
