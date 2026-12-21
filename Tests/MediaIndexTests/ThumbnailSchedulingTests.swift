import CoreGraphics
import Foundation
import Testing
@testable import MediaIndex

private actor WorkGate {
    private var open = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    private(set) var started = 0

    func wait() async {
        started += 1
        if !open { await withCheckedContinuation { waiters.append($0) } }
    }

    func release() {
        open = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

@Suite struct ThumbnailSchedulingTests {
    private func photo(_ id: Int) -> MediaItem {
        let url = URL(fileURLWithPath: "/tmp/test-\(id).jpg")
        let stamp = FileStamp(url: url, size: 1, modified: nil, created: nil, inode: UInt64(id))
        return MediaItem(id: "\(id)", primary: MediaFile(stamp: stamp, metadata: Metadata(kind: .still)))
    }

    private func thumbnail() throws -> Thumbnail {
        let image = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        return Thumbnail(image: image, colors: [0, 0, 0, 0], representation: .picture)
    }

    @Test func visiblePromotionUsesReservedCapacityWithoutRestarting() async throws {
        let gate = WorkGate()
        let image = try thumbnail()
        let cache = Thumbnails(limit: 2, decoder: { _, _ in await gate.wait(); return image })
        let a = photo(0), b = photo(1)
        let first = Task { await cache.load(a, visible: false) }
        for _ in 0..<100 where await gate.started == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let second = Task { await cache.load(b, visible: false) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await gate.started == 1)
        for _ in 0..<100 where await gate.started < 2 {
            await cache.promote(b)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await gate.started == 2)
        await gate.release()
        #expect(await first.value != nil)
        #expect(await second.value != nil)
        #expect(await gate.started == 2)
    }

    @Test func backgroundSavesLeaveDecodeCapacityFreeAndCanBeCancelled() async throws {
        let directory = try Fixture()
        defer { directory.remove() }
        let disk = ThumbnailDisk(directory: directory.url)
        let image = try thumbnail()
        let gate = WorkGate()
        let cache = Thumbnails(limit: 1, disk: disk, decoder: { _, _ in image }, encoder: { _ in
            await gate.wait()
            return Data(count: 32)
        }, backgroundWrites: true)
        let items = (0..<8).map(photo)
        let requests = Task {
            for item in items { _ = await cache.load(item) }
        }
        for _ in 0..<200 where await cache.cost < 8 * image.image.bytesPerRow * 8 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await cache.cost == items.count * image.image.bytesPerRow * image.image.height)
        #expect(await disk.usage == 0)
        #expect(await gate.started <= 2)
        await cache.cancelSaves()
        await gate.release()
        await requests.value
        await cache.prefetch(items)
        #expect(await disk.usage == 0)
    }

    @Test func backgroundPrefetchCanBeReopenedFromDisk() async throws {
        let directory = try Fixture()
        defer { directory.remove() }
        let image = try thumbnail()
        let cache = Thumbnails(disk: ThumbnailDisk(directory: directory.url),
                               decoder: { _, _ in image }, backgroundWrites: true)
        let items = (0..<24).map(photo)
        await cache.prefetch(items)
        let warm = Thumbnails(disk: ThumbnailDisk(directory: directory.url), decoder: { _, _ in nil })
        for item in items { #expect(await warm.load(item) != nil) }
    }

    @Test func diskEvictionRespectsHitsReplacementsAndClear() async throws {
        let directory = try Fixture()
        defer { directory.remove() }
        let disk = ThumbnailDisk(directory: directory.url, budget: 96)
        let keys = (0..<12).map { ThumbnailKey(photo($0)) }
        let value = Data(count: 32)
        for key in keys.prefix(3) { await disk.write(value, for: key) }
        for key in keys.dropFirst(3) {
            #expect(await disk.read(keys[0]) == value)
            await disk.write(value, for: key)
            #expect(await disk.usage == 96)
        }
        #expect(await disk.read(keys[9]) == nil)
        await disk.write(Data(count: 64), for: keys[0])
        #expect(await disk.read(keys[10]) == nil)
        #expect(await disk.read(keys[11]) == value)
        #expect(await disk.usage == 96)
        await disk.clear()
        #expect(await disk.usage == 0)
        await disk.write(value, for: keys[3])
        #expect(await disk.read(keys[3]) == value)
    }
}
