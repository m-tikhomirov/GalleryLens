import AppKit
import AVFoundation
import CoreImage
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

public struct Thumbnail: Sendable {
    /// A photo or a video frame, a Quick Look rendering of a document's content (or a song's
    /// artwork), or only the type's icon. A document with only an icon gets no live preview.
    public enum Representation: UInt8, Sendable { case picture, content, icon }

    public let image: CGImage
    public let colors: [UInt32]
    public let representation: Representation

    private static let context = CIContext(options: [.cacheIntermediates: false])
    init(image: CGImage, colors: [UInt32], representation: Representation) {
        self.image = image
        self.colors = colors
        self.representation = representation
    }
    public init(image: CGImage, representation: Representation = .picture) {
        self.image = image
        self.representation = representation
        let input = CIImage(cgImage: image)
        let small = input.transformed(by: CGAffineTransform(scaleX: 2 / input.extent.width,
                                                            y: 2 / input.extent.height), highQualityDownsample: true)
        var bytes = [UInt8](repeating: 0, count: 16)
        Self.context.render(small, toBitmap: &bytes, rowBytes: 8, bounds: CGRect(x: 0, y: 0, width: 2, height: 2),
                            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        colors = stride(from: 0, to: 16, by: 4).map {
            UInt32(bytes[$0]) << 16 | UInt32(bytes[$0 + 1]) << 8 | UInt32(bytes[$0 + 2])
        }
    }
}

public struct ThumbnailKey: Hashable, Sendable, Codable {
    public let primary: FileStamp
    public let motion: FileStamp?
    public let edge: Int
    public init(_ item: MediaItem, edge: Int = 768) {
        primary = item.primary.stamp
        motion = item.motion?.stamp
        self.edge = edge
    }
}

/// Where images for files that aren't photos or movies come from. Tests replace these to see
/// exactly what is asked for.
public struct ThumbnailSources: Sendable {
    /// Quick Look's rendering of a file's content. Only music and documents ever reach it.
    public var content: @Sendable (URL, Int) async -> CGImage?
    /// The icon for a type, without reading the file at all.
    public var icon: @Sendable (UTType?, Int) async -> CGImage?

    public init(content: @escaping @Sendable (URL, Int) async -> CGImage?,
                icon: @escaping @Sendable (UTType?, Int) async -> CGImage?) {
        self.content = content
        self.icon = icon
    }

    public static let system = ThumbnailSources(content: { url, edge in
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: edge, height: edge), scale: 1,
                                                   representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }, icon: { type, edge in
        await MainActor.run {
            let icon = NSWorkspace.shared.icon(for: type ?? .data)
            var rect = CGRect(x: 0, y: 0, width: edge, height: edge)
            return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
    })
}

public actor Thumbnails {
    public static let shared = Thumbnails(disk: .shared, backgroundWrites: true)
    public typealias Decoder = @Sendable (MediaItem, Int) async -> Thumbnail?
    public typealias Encoder = @Sendable (Thumbnail) async -> Data?
    private struct Waiter {
        let id: UUID
        let key: ThumbnailKey
        var visible: Bool
        let waiter: CheckedContinuation<Bool, Never>
    }
    /// A thumbnail being made, shared by everyone who asked for it meanwhile.
    private struct Flight {
        let task: Task<Thumbnail?, Never>
        var callers: Int
        var visible: Bool
    }
    private var flights = [ThumbnailKey: Flight]()
    private var waiters = [Waiter]()
    private var free: Int
    private let reserved: Int
    private let budget: Int
    private let disk: ThumbnailDisk?
    private let decode: Decoder
    private let encode: Encoder
    private let backgroundWrites: Bool
    // Keep at most two encodes running and ten waiting. Only optional disk
    // copies are skipped if rapid scrolling outruns both writers.
    private var writers = [Task<Void, Never>?](repeating: nil, count: 2)
    private var nextWriter = 0
    private var saves = [ThumbnailKey: Task<Void, Never>]()
    private var cache = [ThumbnailKey: Thumbnail]()
    private var order = [ThumbnailKey]()
    public private(set) var cost = 0

    public init(limit: Int = 5, budget: Int = 300_000_000, disk: ThumbnailDisk? = nil, decoder: Decoder? = nil,
                encoder: Encoder? = nil, backgroundWrites: Bool = false) {
        self.disk = disk
        self.backgroundWrites = backgroundWrites
        self.free = max(1, limit)
        // Keep a permit available for the first on-screen cell even when
        // prefetch or the day strip reaches the loader before the grid.
        reserved = limit > 1 ? 1 : 0
        self.budget = budget
        self.decode = decoder ?? { await Self.render($0, edge: $1, sources: .system) }
        self.encode = encoder ?? { await $0.serialized() }
    }

    private func acquire(_ key: ThumbnailKey, visible: Bool) async -> Bool {
        if free > (visible ? 0 : reserved) { free -= 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                waiters.append(Waiter(id: id, key: key, visible: visible, waiter: c))
            }
        } onCancel: { Task { await self.cancel(id) } }
    }

    private func cancel(_ id: UUID) {
        if let i = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: i).waiter.resume(returning: false)
        }
    }

    private func release() {
        free += 1
        admitNext()
    }

    private func admitNext() {
        guard free > 0, !waiters.isEmpty else { return }
        let visible = waiters.firstIndex { $0.visible }
        guard visible != nil || free > reserved else { return }
        let i = visible ?? 0
        free -= 1
        waiters.remove(at: i).waiter.resume(returning: true)
    }

    private func hit(_ key: ThumbnailKey) -> Thumbnail? {
        if let result = cache[key] {
            order.removeAll { $0 == key }
            order.append(key)
            return result
        }
        return nil
    }

    /// A tile can cross the viewport boundary while waiting for a decode.
    /// Promote the existing work without cancelling any of its other callers.
    public func promote(_ item: MediaItem) {
        promote(ThumbnailKey(item))
    }

    private func promote(_ key: ThumbnailKey) {
        guard flights[key]?.visible == false else { return }
        flights[key]?.visible = true
        if let i = waiters.firstIndex(where: { $0.key == key }) {
            waiters[i].visible = true
            admitNext()
        }
    }

    public func load(_ item: MediaItem, visible: Bool = true) async -> Thumbnail? {
        let key = ThumbnailKey(item)
        guard item.metadata.failure == nil, !Task.isCancelled else { return nil }
        if let image = hit(key) { return image }
        // One load per key: a tile, the backdrop, the deck and a prefetch asking at once all get
        // the same answer, and only that answer reaches the disk.
        let task: Task<Thumbnail?, Never>
        if let flight = flights[key] {
            task = flight.task
            flights[key]?.callers += 1
            // Someone on screen is waiting now: a queued prefetch moves up.
            if visible { promote(key) }
        } else {
            task = Task { await self.make(item, key: key) }
            flights[key] = Flight(task: task, callers: 1, visible: visible)
        }
        let result = await withTaskCancellationHandler { await task.value } onCancel: {
            Task { await self.leave(key, task) }
        }
        if flights[key]?.task == task { flights[key] = nil }
        return Task.isCancelled ? nil : result
    }

    /// A caller stopped waiting; the work stops when nobody is left.
    private func leave(_ key: ThumbnailKey, _ task: Task<Thumbnail?, Never>) {
        guard var flight = flights[key], flight.task == task else { return }
        flight.callers -= 1
        if flight.callers > 0 { flights[key] = flight; return }
        flights[key] = nil
        task.cancel()
    }

    private func make(_ item: MediaItem, key: ThumbnailKey) async -> Thumbnail? {
        // A document package that couldn't be fingerprinted can't be trusted by stamp on disk.
        let disk = key.primary.cacheable && key.motion?.cacheable != false ? self.disk : nil
        guard !Task.isCancelled, await acquire(key, visible: flights[key]?.visible == true) else { return nil }
        defer { release() }
        guard !Task.isCancelled else { return nil }
        if let image = hit(key) { return image }
        var loaded: Thumbnail?
        if let data = await disk?.read(key) { loaded = await Thumbnail.restore(data, edge: key.edge) }
        if loaded == nil && !Task.isCancelled {
            loaded = await decode(item, key.edge)
            if let disk, let loaded, !Task.isCancelled {
                if backgroundWrites {
                    scheduleSave(loaded, key: key, disk: disk)
                } else if let data = await encode(loaded), !Task.isCancelled {
                    // Standalone callers can require the disk copy before load returns.
                    await disk.write(data, for: key)
                }
            }
        }
        guard let result = loaded, !Task.isCancelled else { return nil }
        if let existing = hit(key) { return existing }
        cache[key] = result
        order.append(key)
        cost += result.image.bytesPerRow * result.image.height
        while cost > budget, !order.isEmpty {
            if let evicted = cache.removeValue(forKey: order.removeFirst()) {
                cost -= evicted.image.bytesPerRow * evicted.image.height
            }
        }
        return result
    }

    private func scheduleSave(_ image: Thumbnail, key: ThumbnailKey, disk: ThumbnailDisk) {
        guard saves[key] == nil, saves.count < 12 else { return }
        let previous = writers[nextWriter]
        let save = Task(priority: .utility) { [encode] in
            await previous?.value
            if !Task.isCancelled, let data = await encode(image), !Task.isCancelled {
                await disk.write(data, for: key)
            }
            saves[key] = nil
        }
        saves[key] = save
        writers[nextWriter] = save
        nextWriter = (nextWriter + 1) % writers.count
    }

    public func cancelSaves() {
        for task in saves.values { task.cancel() }
    }

    private func prefetchOne(_ item: MediaItem) async {
        _ = await load(item, visible: false)
        // Pace whole-folder prefetch by disk throughput without holding a decode permit.
        if backgroundWrites { await saves[ThumbnailKey(item)]?.value }
    }

    public func prefetch(_ items: [MediaItem]) async {
        await withTaskGroup(of: Void.self) { group in
            var iterator = items.makeIterator()
            func enqueue() {
                if let item = iterator.next() {
                    group.addTask(priority: .utility) { await self.prefetchOne(item) }
                }
            }
            for _ in 0..<5 { enqueue() }
            while await group.next() != nil && !Task.isCancelled { enqueue() }
            group.cancelAll()
        }
    }

    @concurrent public static func render(_ item: MediaItem, edge: Int, sources: ThumbnailSources) async -> Thumbnail? {
        switch item.kind {
        case .audio, .document:
            if let image = await sources.content(item.url, edge).flatMap({ fitted($0, edge: edge) }) {
                return Thumbnail(image: image, representation: .content)
            }
            return await icon(item, edge: edge, sources: sources)
        case .other:
            // Never Quick Look: an unknown or network-capable file shows only its type's icon.
            return await icon(item, edge: edge, sources: sources)
        case .still, .live, .video:
            break
        }
        if item.kind == .video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: edge, height: edge)
            guard let frame = try? await generator.image(at: .zero) else { return nil }
            return Thumbnail(image: frame.image)
        }
        return autoreleasepool {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceShouldCacheImmediately: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: edge] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                  CGImageSourceGetStatusAtIndex(source, 0).rawValue >= 0 else { return nil }
            return Thumbnail(image: image)
        }
    }

    static func icon(_ item: MediaItem, edge: Int, sources: ThumbnailSources) async -> Thumbnail? {
        let type = Classifier.contentType(item.url, isPackage: item.primary.stamp.isPackage)
        guard let image = await sources.icon(type, edge).flatMap({ fitted($0, edge: edge) }) else { return nil }
        return Thumbnail(image: image, representation: .icon)
    }

    /// A picture no larger than asked for. AppKit may hand back a bigger bitmap than the size
    /// proposed (a 1024-pixel icon), which the disk cache would refuse to read back.
    public static func fitted(_ image: CGImage, edge: Int) -> CGImage? {
        guard image.width > edge || image.height > edge else { return image }
        let scale = Double(edge) / Double(max(image.width, image.height))
        let width = max(1, Int((Double(image.width) * scale).rounded(.down)))
        let height = max(1, Int((Double(image.height) * scale).rounded(.down)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
