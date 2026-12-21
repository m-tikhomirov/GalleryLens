import AVFoundation
import Testing
@testable import GalleryLens

@MainActor @Suite struct VideoStepTests {
    @Test func skippedVideosNeverStartOrReportFailure() async throws {
        let model = bigModel()
        defer { model.stop() }
        let items = [makePhoto(1), makePhoto(2, kind: .video), makePhoto(3, kind: .video), makePhoto(4)]
        model.replace(items)
        model.activate(items[0])
        for index in 1...2 {
            model.step(1)
            #expect(model.selected == items[index] && model.playback.item == items[index])
            #expect(model.playback.player == nil)
        }
        model.step(1)
        try await Task.sleep(for: .milliseconds(550))
        #expect(model.playback.item == items[3] && model.playback.player == nil)
        #expect(model.failures.isEmpty)
        model.step(-1)
        model.closeStage()
        try await Task.sleep(for: .milliseconds(550))
        #expect(model.playback.item == nil && model.playback.player == nil)
        #expect(model.failures.isEmpty)
    }

    @Test func directOpenAndFullScreenStillAttachImmediately() throws {
        let model = bigModel()
        defer { model.stop() }
        let items = [makePhoto(1), makePhoto(2, kind: .video)]
        model.replace(items)
        model.activate(items[1])
        let original = try #require(model.playback.player)
        model.step(1)
        #expect(original.rate == 0 && model.playback.player == nil)
        model.enterFullScreen()
        model.step(-1)
        let current = try #require(model.playback.player)
        #expect(current !== original)
    }
}
