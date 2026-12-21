import ImageIO
import MediaIndex
import Observation
import Foundation

struct PhotoRequest: Hashable, Sendable {
    let key: ThumbnailKey
    let hdr: Bool
    let edge: Int

    static func displayEdge(for item: MediaItem, in box: CGSize) -> Int {
        let w = CGFloat(item.metadata.width), h = CGFloat(item.metadata.height)
        guard w > 0, h > 0 else { return 1 }
        let fitted = w >= h ? min(w, box.width, box.height * w / h) : min(h, box.height, box.width * h / w)
        return Int(ceil(fitted))
    }

    init(_ item: MediaItem, displayEdge: Int, hdr: Bool, full: Bool) {
        key = ThumbnailKey(item)
        self.hdr = hdr && item.metadata.hdr
        let original = max(item.metadata.width, item.metadata.height)
        edge = full ? original : min(original, max(1, displayEdge))
    }
}

// Serialize expensive decodes, so rapid navigation cannot pile up full-size HDR work.
actor PhotoDecoder {
    static let shared = PhotoDecoder()
    func decode(_ request: PhotoRequest) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: request.edge,
                kCGImageSourceDecodeRequest: request.hdr ? kCGImageSourceDecodeToHDR : kCGImageSourceDecodeToSDR
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(request.key.primary.url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        }
    }
}

@MainActor @Observable final class PhotoDeck {
    typealias Decode = @Sendable (PhotoRequest) async -> CGImage?
    private let decode: Decode
    private(set) var images = [String: CGImage]()
    @ObservationIgnored private var requests = [String: PhotoRequest]()
    @ObservationIgnored private var work = [String: Task<Void, Never>]()
    @ObservationIgnored var failed: ((MediaItem) -> Void)?

    init(decode: Decode? = nil) { self.decode = decode ?? { await PhotoDecoder.shared.decode($0) } }

    func load(_ carousel: MediaCarousel, box: CGSize, hdr: Bool, zoomed: Bool) {
        let current = carousel.item(at: 0)?.id
        let neighbors = carousel.entries.sorted { abs($0.offset) < abs($1.offset) }.map(\.item)
            .filter { $0.kind == .live || $0.kind == .still }
        for id in Array(requests.keys) where !neighbors.contains(where: { $0.id == id }) {
            work.removeValue(forKey: id)?.cancel()
            images[id] = nil
            requests[id] = nil
        }
        for item in neighbors {
            let id = item.id
            let edge = PhotoRequest.displayEdge(for: item, in: box)
            let request = PhotoRequest(item, displayEdge: edge, hdr: hdr, full: zoomed && id == current)
            guard requests[id] != request else { continue }
            work[id]?.cancel()
            if requests[id]?.key != request.key || requests[id]?.hdr != request.hdr || id != current {
                images[id] = nil
            }
            requests[id] = request
            work[id] = Task(priority: id == current ? .userInitiated : .utility) { [weak self, decode] in
                let image = await decode(request)
                guard !Task.isCancelled, let self, requests[id] == request else { return }
                work[id] = nil
                if let image { images[id] = image }
                else { failed?(item) }
            }
        }
    }
    func clear() {
        work.values.forEach { $0.cancel() }
        work.removeAll()
        images.removeAll()
        requests.removeAll()
    }
}

struct ZoomState {
    var pixels = CGSize.zero
    var card = CGSize.zero
    var canvas = CGSize.zero
    var backing: CGFloat = 2
    private(set) var ratio: CGFloat?
    private(set) var offset = CGSize.zero
    var active: Bool { ratio != nil }
    var fitRatio: CGFloat {
        guard pixels.width > 0, pixels.height > 0, card.width > 0, card.height > 0 else { return 1 }
        return min(card.width / pixels.width, card.height / pixels.height) * backing
    }
    var scale: CGFloat { ratio ?? fitRatio }
    var size: CGSize { CGSize(width: pixels.width * scale / backing, height: pixels.height * scale / backing) }

    mutating func fit() { ratio = nil; offset = .zero }

    // Anchor is the click or pinch centre in points relative to the image viewport's centre.
    mutating func set(_ target: CGFloat, anchor: CGPoint = .zero, actual: Bool = false) {
        guard target > 0, target.isFinite, scale > 0 else { return }
        // Compare what zoom will really reach: a small photo filling the screen may already sit
        // past the 4× ceiling, and zooming "in" there must not shrink it. Actual Size still may.
        let next = min(4, target)
        if !actual && next <= fitRatio { fit(); return }
        let change = next / scale
        ratio = next
        pan(to: CGSize(width: anchor.x + (offset.width - anchor.x) * change,
                       height: anchor.y + (offset.height - anchor.y) * change))
    }

    mutating func pan(to point: CGSize) {
        guard active else { return }
        let x = max(0, (size.width - canvas.width) / 2)
        let y = max(0, (size.height - canvas.height) / 2)
        offset = CGSize(width: min(x, max(-x, point.width)), height: min(y, max(-y, point.height)))
    }
}
