import AVFoundation
import AppKit
import MediaIndex
import Testing
@testable import GalleryLens

private actor ManualClock {
    var waits: [Duration] = []
    var pending: [CheckedContinuation<Void, Never>] = []
    func sleep(_ interval: Duration) async {
        waits.append(interval)
        await withCheckedContinuation { pending.append($0) }
    }
    func fire() {
        pending.forEach { $0.resume() }
        pending.removeAll()
    }
    func until(_ n: Int) async throws {
        for _ in 0..<100 where waits.count < n { try await Task.sleep(for: .milliseconds(5)) }
        try #require(waits.count == n)
    }
}

@Suite struct SlideshowTests {
    @Test @MainActor func timingAndPolicy() async throws {
        let prefs = Preferences(ephemeral: true)
        prefs.interval = 5
        prefs.videos = .skip
        let clock = ManualClock()
        let model = ViewerModel(preferences: prefs, deck: PhotoDeck { _ in blankImage() })
        let photos = [makePhoto(1), makePhoto(2, kind: .video), makePhoto(3)]
        model.replace(photos)
        model.startSlideshow { await clock.sleep($0) }
        defer { model.stop() }
        let show = try #require(model.slideshow)
        try await clock.until(1)
        #expect(await clock.waits == [.seconds(5)])
        #expect(model.selected == photos[0] && model.stageItems.count == 2)
        await clock.fire()
        try await clock.until(2)
        #expect(model.selected == photos[2])
        show.toggle()
        await clock.fire()
        #expect(show.paused && model.selected == photos[2])
        show.toggle()
        try await clock.until(3)
        show.toggle()
        await clock.fire()
        model.endSlideshow()
        #expect(model.onStage && model.slideshow == nil && model.selected == photos[2])
        model.closeStage()
        model.replace([photos[1]])
        model.startSlideshow()
        #expect(model.slideshow == nil)
        prefs.videos = .firstTen
        #expect(model.slides().count == 1)
        #expect(model.slides(day: "2024-10-20").isEmpty)
    }

    @Test @MainActor func singleMutedPreview() async throws {
        let a = ViewerModel(preferences: Preferences(ephemeral: true))
        let b = ViewerModel(preferences: Preferences(ephemeral: true))
        let clip = makePhoto(33, kind: .video)
        a.preview.start(clip, owner: a)
        b.preview.start(clip, owner: b)
        // The preview starts after a short delay; under a busy parallel run, wait for it rather
        // than a fixed time.
        for _ in 0..<200 where b.preview.current(clip, owner: b) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(a.preview.current(clip, owner: a) == nil)
        #expect(b.preview.current(clip, owner: b)?.isMuted == true)
        a.preview.stop(owner: a)
        #expect(b.preview.player != nil)
        b.stop()
        #expect(b.preview.player == nil)
    }

    @Test @MainActor func skipAndExplicitOpen() {
        let prefs = Preferences(ephemeral: true)
        prefs.videos = .play
        let model = ViewerModel(preferences: prefs)
        defer { model.stop() }
        let items = [makePhoto(1),makePhoto(2, kind: .video),makePhoto(3),makePhoto(4)]
        model.replace(items)
        model.select(items[1])
        model.startSlideshow()
        prefs.videos = .skip
        model.slideshow?.refresh()
        #expect(model.selected == items[2])
        model.markFailed(items[2])
        #expect(model.selected == items[3])
        model.markFailed(items[3])
        #expect(model.selected == items[0])
        model.activate(items[1])
        #expect(model.slideshow == nil && model.selected == items[1] && model.onStage)
    }

    /// A paused show that loses its last slide to a rescan ends and leaves the stage: the song
    /// the selection falls to is neither opened nor played.
    @Test @MainActor func aShowWithNothingLeftNeverStartsASong() async throws {
        let clock = ManualClock()
        let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in blankImage() })
        defer { model.stop() }
        let photo = makePhoto(1), song = makePhoto(2, kind: .audio)
        model.replace([photo, song])
        model.setFilter(.all)
        model.startSlideshow { await clock.sleep($0) }
        let show = try #require(model.slideshow)
        #expect(model.selected == photo && model.onStage)
        show.toggle()
        #expect(show.paused)
        model.replace([song])
        #expect(model.slideshow == nil && !model.onStage)
        #expect(model.playback.item == nil && model.playback.player == nil)

        // Esc still comes back to the deck on the slide showing.
        model.replace([photo, song])
        model.startSlideshow { await clock.sleep($0) }
        model.endSlideshow()
        #expect(model.slideshow == nil && model.onStage && model.selected == photo)
    }

    /// A show keeps to the section it was started in: when a rescan empties that section, the
    /// window may fall back to another, but the show doesn't take that section's slides.
    @Test @MainActor func aShowKeepsToItsSection() async throws {
        let clock = ManualClock()
        let prefs = Preferences(ephemeral: true)
        prefs.videos = .firstTen
        let model = ViewerModel(preferences: prefs, deck: PhotoDeck { _ in blankImage() })
        defer { model.stop() }
        let still = makePhoto(1), video = makePhoto(2, kind: .video)
        model.replace([still, video])
        model.setFilter(.photos)
        model.startSlideshow { await clock.sleep($0) }
        #expect(model.slideshow?.scope == .photos && model.selected == still)
        // Photos empties; the window falls back, but the video is no Photos slide.
        model.replace([video])
        #expect(model.slideshow == nil && !model.onStage)
        #expect(model.playback.item == nil && model.playback.player == nil)

        // An All show whose section is hidden by a rescan keeps going on its own visual slides.
        let other = makePhoto(3), paper = makePhoto(4, kind: .document)
        model.replace([still, other, paper])
        model.setFilter(.all)
        model.startSlideshow { await clock.sleep($0) }
        #expect(model.slideshow?.scope == .all)
        model.replace([still, other])
        #expect(!model.visible(.all) || model.filter == .all)
        #expect(model.slideshow != nil && model.onStage)
        #expect(model.stageItems.map(\.id) == [still.id, other.id])
    }

    /// A show asked for right after a section change waits a moment for the gallery, but keeps to
    /// the section asked for: emptied meanwhile, it doesn't start on the fallback.
    @Test @MainActor func aDelayedShowKeepsItsSection() async throws {
        let prefs = Preferences(ephemeral: true)
        prefs.videos = .firstTen
        let model = ViewerModel(preferences: prefs, deck: PhotoDeck { _ in blankImage() })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        model.window = window
        defer { model.stop() }
        let still = makePhoto(1), clip = makePhoto(2, kind: .video)
        model.replace([still, clip])
        model.setFilter(.photos)
        model.startSlideshow { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(model.slideshow == nil && model.requestedFilter == .photos)
        // The still goes before the delayed start runs; the window falls back to the clip.
        model.replace([clip])
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.slideshow == nil && !model.onStage)
        #expect(model.requestedFilter == .photos && model.playback.item == nil)

        // Left alone, the delayed start runs the Photos show.
        model.replace([still, clip])
        model.setFilter(.gallery)
        model.setFilter(.photos)
        model.startSlideshow { _ in try await Task.sleep(for: .seconds(60)) }
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.slideshow?.scope == .photos && model.selected == still)

        // Info asked for while a show waits to start wins: the show never starts over it.
        model.endSlideshow()
        model.closeStage()
        let paper = makePhoto(3, kind: .document)
        model.replace([still, clip, paper])
        model.setFilter(.all)
        model.startSlideshow { _ in try await Task.sleep(for: .seconds(60)) }
        model.info(paper)
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.slideshow == nil && model.onStage && model.selected == paper && model.preferences.info)
    }

    /// A group's show spans days; a change of order mid-show keeps the slide showing and its time
    /// (paused or not), and the show walks and wraps in the new order.
    @Test @MainActor func aGroupShowCarriesOnThroughASort() async throws {
        let clock = ManualClock()
        let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in blankImage() })
        defer { model.stop() }
        // Names asset1…asset4 group under "A"; their days run 3, 1, 2, 4, so Date reorders them.
        func dated(_ number: Int, day: Int) -> MediaItem {
            let photo = makePhoto(number)
            var metadata = photo.metadata
            metadata.capture = Capture(Date(timeIntervalSince1970: Double(day) * 86_400), zone: .gmt, source: .exif)
            return MediaItem(id: photo.id, primary: MediaFile(stamp: photo.primary.stamp, metadata: metadata))
        }
        let a1 = dated(1, day: 3), a2 = dated(2, day: 1), a3 = dated(3, day: 2), other = dated(4, day: 4)
        model.replace([a1, a2, a3, other])
        model.setSort(.name)
        model.select(a1)
        model.startSlideshow(group: "name:A") { await clock.sleep($0) }
        let show = try #require(model.slideshow)
        #expect(show.members == Set([a1, a2, a3, other].map(\.id)))
        model.slideshow?.advance(3)
        #expect(model.selected == other)
        try await Task.sleep(for: .milliseconds(300))
        show.toggle()
        let progress = show.progress()
        #expect(show.paused && progress > 0)
        model.setSort(.date)
        model.reverseSort()
        #expect(model.slideshow === show && model.selected == other && abs(show.progress() - progress) < 0.001)
        // Newest first now (days 4, 3, 2, 1): asset4 leads, then asset1; from the last it wraps.
        #expect(model.stageItems.map(\.id) == ["asset4", "asset1", "asset3", "asset2"])
        show.advance(1)
        #expect(model.selectedID == "asset1")
        show.advance(2)
        #expect(model.selectedID == "asset2")
        show.advance(1)
        #expect(model.selectedID == "asset4")
    }
}
