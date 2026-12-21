import Foundation
import Testing
@testable import MediaIndex

@Test(.enabled(if: ProcessInfo.processInfo.environment["GALLERYLENS_SCALE"] != nil))
func fiveThousand() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let fm = FileManager.default
    try fixture.jpeg("0.jpg")
    for i in 1..<5000 {
        try fm.copyItem(at: fixture.url.appending(path: "0.jpg"), to: fixture.url.appending(path: "\(i).jpg"))
    }
    let items = try await FolderIndex(fixture.url).scan()
    try #require(items.count == 5000)
    let thumbs = Thumbnails()
    for start in stride(from: 0, to: 5000, by: 50) {
        await thumbs.prefetch(Array(items[start..<(start + 50)]))
        #expect(await thumbs.cost <= 300_000_000)
    }
    #expect(await thumbs.cost > 0)
    print("5,000 items, retained thumbnail bytes", await thumbs.cost)
}
