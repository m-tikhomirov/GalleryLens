import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct PaletteStoreTests {
    /// A palette arriving tells only who reads that file's; a reader still waiting for one when the
    /// store lets its slots go is told, and reading again, gets it when it comes.
    @MainActor @Test func aPaletteAwaitedThroughAPurgeArrives() throws {
        let store = PaletteStore(limit: 3)
        let thumbnail = try swatch()
        let a = mock("a", .still)
        let told = Flag(), arrived = Flag()
        withObservationTracking { _ = store[a] } onChange: { told.raised = true }
        for name in ["b", "c", "d"] { store.remember(thumbnail, for: mock(name, .still)) }
        #expect(!told.raised)
        // Three kept: the next palette lets every slot go, a's (still empty, and read) included.
        store.remember(thumbnail, for: mock("e", .still))
        #expect(told.raised)
        // Read again, a waits in a slot of its own (no purge on the way): filling it tells the reader.
        withObservationTracking { #expect(store[a] == nil) } onChange: { arrived.raised = true }
        store.remember(thumbnail, for: a)
        #expect(arrived.raised && store[a] != nil)
    }

    /// Readers alone never empty the store: with as many waiting as it keeps (every header's ring
    /// read), each read again between arrivals, a palette arriving tells only its own reader, and
    /// those in stay in.
    @MainActor @Test func readersAloneNeverEmptyTheStore() throws {
        let store = PaletteStore(limit: 3)
        let thumbnail = try swatch()
        let items = ["a", "b", "c"].map { mock($0, .still) }
        for (index, item) in items.enumerated() {
            let told = items.map { _ in Flag() }
            for (reader, other) in items.enumerated() {
                withObservationTracking { _ = store[other] } onChange: { told[reader].raised = true }
            }
            store.remember(thumbnail, for: item)
            #expect(told.map(\.raised) == items.indices.map { $0 == index })
            #expect(items.prefix(index + 1).allSatisfy { store[$0] != nil })
        }
    }
}
