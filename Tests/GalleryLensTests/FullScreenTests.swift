import AppKit
import ImageIO
import MediaIndex
import SwiftUI
import Testing
@testable import GalleryLens

/// A window that records native full-screen toggles. Tests deliver its notifications by hand,
/// or withhold them to play a window that refuses.
@MainActor private final class FakeWindow {
    var on = false
    var toggles = 0
    init(on: Bool = false) { self.on = on }
    var seam: WindowScreen { WindowScreen(isFullScreen: { [unowned self] in on }, toggle: { [unowned self] in toggles += 1 }) }
}

/// Decodes every photo to a small blank image, so nothing is marked as unreadable.
private func blank(_ request: PhotoRequest) async -> CGImage? {
    CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
}

@MainActor private func openModel(_ window: FakeWindow) -> (ViewerModel, [MediaItem]) {
    let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck(decode: blank))
    let items = (0..<6).map { makePhoto($0) }
    model.replace(items)
    model.screen = window.seam
    model.native.timeout = .milliseconds(30)
    model.activate(items[1])
    return (model, items)
}

private var space: NSEvent { keyDown(49, " ") }

private var escape: NSEvent { keyDown(53, "\u{1b}") }

@MainActor private func enterCompletes(_ model: ViewerModel, _ window: FakeWindow) {
    model.screenWillEnter()
    window.on = true
    model.screenDidEnter()
}

@MainActor private func exitCompletes(_ model: ViewerModel, _ window: FakeWindow) {
    model.screenWillExit()
    window.on = false
    model.screenDidExit()
}

@Suite struct FullScreenTests {
    @MainActor @Test func spaceTogglesFullScreen() {
        let window = FakeWindow()
        let (model, items) = openModel(window)
        #expect(model.key(space) && model.fullScreen && window.toggles == 1)
        enterCompletes(model, window)
        // Stepping keeps it; a held Space toggles once.
        model.step(1)
        #expect(model.fullScreen && model.selectedID == items[2].id)
        #expect(model.key(keyDown(49, " ", repeating: true)) && model.fullScreen && window.toggles == 1)
        #expect(model.key(space) && !model.fullScreen && window.toggles == 2)
        exitCompletes(model, window)
        #expect(!window.on && model.onStage && !model.native.owned)
    }

    @MainActor @Test func spaceInTheGalleryOpensFullScreen() {
        let window = FakeWindow()
        let (model, items) = openModel(window)
        model.closeStage()
        model.select(items[3])
        #expect(model.key(space))
        #expect(model.onStage && model.fullScreen && model.selectedID == items[3].id && window.toggles == 1)
    }

    @MainActor @Test func escapeUnwindsOneStepAtATime() {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.startSlideshow(wait: { _ in try await Task.sleep(for: .seconds(3600)) })
        model.enterFullScreen()
        enterCompletes(model, window)
        #expect(model.key(escape) && !model.fullScreen && model.slideshow != nil)
        exitCompletes(model, window)
        #expect(model.key(escape) && model.slideshow == nil && model.onStage)
        #expect(model.key(escape) && !model.onStage)
    }

    @MainActor @Test func escapeFitsAZoomBeforeLeaving() {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.viewport(card: CGSize(width: 800, height: 480), canvas: CGSize(width: 1400, height: 900), backing: 2)
        model.enterFullScreen()
        model.actualSize()
        #expect(model.zoom.active)
        #expect(model.key(escape) && !model.zoom.active && model.fullScreen)
        #expect(model.key(escape) && !model.fullScreen)
    }

    /// Requests made while the window is still moving are recorded; its completion heads for the
    /// latest one.
    @MainActor @Test func interruptedSequencesEndWhereTheLatestRequestSays() {
        for interruption in ["escape", "space", "close"] {
            let window = FakeWindow()
            let (model, _) = openModel(window)
            model.enterFullScreen()
            #expect(window.toggles == 1 && model.native.phase == .entering)
            switch interruption {
            case "escape": _ = model.key(escape)
            case "space": _ = model.key(space)
            default: model.closeStage()
            }
            #expect(!model.fullScreen && window.toggles == 1)
            enterCompletes(model, window)
            #expect(window.toggles == 2 && model.native.phase == .leaving)
            exitCompletes(model, window)
            #expect(!window.on && model.native.phase == .idle && !model.native.owned)
        }
    }

    @MainActor @Test func refusedEntryIsTriedOnceUntilAskedAgain() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.enterFullScreen()
        try await eventually { model.native.failed }
        try await Task.sleep(for: .milliseconds(150))
        // Several timeouts later: still the one attempt, the item mode shown inside the window.
        #expect(window.toggles == 1 && model.fullScreen && model.native.failed && !model.native.owned)
        model.leaveFullScreen()
        #expect(window.toggles == 1)
        model.enterFullScreen()
        #expect(window.toggles == 2)
        try await Task.sleep(for: .milliseconds(200))
        #expect(window.toggles == 2)
    }

    @MainActor @Test func refusedExitHandsTheWindowToTheUser() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.enterFullScreen()
        enterCompletes(model, window)
        model.leaveFullScreen()
        #expect(window.toggles == 2)
        try await eventually { model.native.phase == .idle }
        #expect(window.on && !model.native.owned && window.toggles == 2)
        // The next full cycle leaves the window alone.
        model.enterFullScreen()
        model.leaveFullScreen()
        #expect(window.on && window.toggles == 2)
    }

    @MainActor @Test func aWindowAlreadyFullScreenStaysThatWay() {
        let window = FakeWindow(on: true)
        let (model, _) = openModel(window)
        model.enterFullScreen()
        model.leaveFullScreen()
        #expect(window.on && window.toggles == 0)
    }

    @MainActor @Test func leavingByTheGreenButtonLeavesTheItemMode() {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.enterFullScreen()
        enterCompletes(model, window)
        exitCompletes(model, window)
        #expect(!model.fullScreen && !model.native.owned && window.toggles == 1)
    }

    @MainActor @Test func infoDuringAShowEndsItAndShowsTheInfo() {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.preferences.info = true
        model.startSlideshow(wait: { _ in try await Task.sleep(for: .seconds(3600)) })
        model.enterFullScreen()
        enterCompletes(model, window)
        #expect(model.key(keyDown(34, "i")))
        #expect(model.slideshow == nil && !model.fullScreen && model.preferences.info && model.onStage)
    }

    @MainActor @Test func doubleClickIsFullScreenAndOptionZooms() {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.viewport(card: CGSize(width: 800, height: 480), canvas: CGSize(width: 1400, height: 900), backing: 2)
        model.doubleClicked(option: false)
        #expect(model.fullScreen)
        model.doubleClicked(option: false)
        #expect(!model.fullScreen)
        // Option zooms where the item can; past fit, a plain double click is still full screen
        // and Option fits.
        model.doubleClicked(option: true)
        #expect(model.zoom.active && !model.fullScreen)
        model.doubleClicked(option: false)
        #expect(model.fullScreen && model.zoom.active)
        model.doubleClicked(option: true)
        #expect(!model.zoom.active && model.fullScreen)
        // In a show nothing zooms, so Option is full screen too.
        model.leaveFullScreen()
        model.startSlideshow(wait: { _ in try await Task.sleep(for: .seconds(3600)) })
        model.doubleClicked(option: true)
        #expect(model.fullScreen && !model.zoom.active && model.slideshow != nil)
        model.doubleClicked(option: false)
        #expect(!model.fullScreen && model.slideshow != nil)
    }

    /// The user's own exit began (green button) on a window they made full screen; Space before it
    /// finished still counts.
    @MainActor @Test func aRequestDuringAnOutsideExitSurvivesIt() {
        let window = FakeWindow(on: true)
        let (model, _) = openModel(window)
        model.screenWillExit()
        #expect(model.key(space) && model.fullScreen && window.toggles == 0)
        window.on = false
        model.screenDidExit()
        #expect(model.fullScreen && window.toggles == 1 && model.native.owned)
    }

    @MainActor @Test func anOutsideTransitionThatNeverEndsIsSettled() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.screenWillEnter()
        #expect(model.native.phase == .entering)
        try await eventually { model.native.phase == .idle }
        #expect(model.native.phase == .idle && !model.native.failed)
        #expect(model.key(space) && model.fullScreen && window.toggles == 1)
    }

    @MainActor @Test func aStaleWatchdogLeavesANewerTransitionAlone() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.native.timeout = .milliseconds(80)
        model.enterFullScreen()
        let first = model.native.attempt
        // Later attempts wait far longer, so only the first attempt's timer could act below.
        model.native.timeout = .seconds(5)
        // The window takes its time; the user leaves, then asks again before the first timer fires.
        model.screenWillEnter()
        window.on = true
        model.screenDidEnter()
        #expect(window.toggles == 1)
        model.leaveFullScreen()
        #expect(model.native.attempt == first + 1 && model.native.phase == .leaving)
        try await Task.sleep(for: .milliseconds(40))
        window.on = false
        model.screenDidExit()
        model.enterFullScreen()
        #expect(model.native.phase == .entering && window.toggles == 3)
        try await Task.sleep(for: .milliseconds(150))
        // The first attempt's deadline has passed; only the newest attempt's own timer may act.
        #expect(model.native.phase == .entering && !model.native.failed)
    }

    @MainActor @Test func aFileOpenedFromOutsideStartsInTheDeck() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.jpg", "b.jpg"] {
            let ctx = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let dest = try #require(CGImageDestinationCreateWithURL(folder.appending(path: name) as CFURL, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
            #expect(CGImageDestinationFinalize(dest))
        }
        let window = FakeWindow()
        let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck(decode: blank))
        defer { model.stop() }
        model.screen = window.seam
        model.receive(OpenRequest(folder.appending(path: "a.jpg")))
        for _ in 0..<200 where !model.onStage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.onStage && model.selected?.name == "a.jpg")
        model.enterFullScreen()
        #expect(model.fullScreen)
        model.receive(OpenRequest(folder.appending(path: "b.jpg")))
        #expect(model.onStage)
        #expect(!model.fullScreen)
        #expect(model.selected?.name == "b.jpg")
    }

    /// The user's own exit happened, but its didExit never came: the timeout settles it as an
    /// exit, so the window isn't put straight back into full screen.
    @MainActor @Test func anOutsideExitWithoutItsNotificationStillEnds() async throws {
        let window = FakeWindow(on: true)
        let (model, _) = openModel(window)
        model.enterFullScreen()
        #expect(model.fullScreen && window.toggles == 0)
        model.screenWillExit()
        window.on = false
        try await eventually { model.native.phase == .idle }
        #expect(!model.fullScreen && window.toggles == 0 && model.native.phase == .idle)
    }

    @MainActor @Test func aRequestDuringAnUnfinishedOutsideExitIsKept() async throws {
        let window = FakeWindow(on: true)
        let (model, _) = openModel(window)
        model.screenWillExit()
        #expect(model.key(space) && model.fullScreen)
        window.on = false
        try await eventually { model.native.failed }
        // The request survived the exit and got its one try (this fake window refuses it).
        #expect(model.fullScreen && window.toggles == 1)
        // The exit's own didExit, arriving after all that, is old news.
        model.screenDidExit()
        #expect(model.fullScreen && window.toggles == 1)
        // A genuine later exit of the user's still works.
        window.on = true
        model.screenWillExit()
        window.on = false
        model.screenDidExit()
        #expect(!model.fullScreen)
    }

    /// Space, Esc, Space against a window that refuses: the first refusal ends only its own
    /// request, so the last Space gets one try of its own, and then it stops.
    @MainActor @Test func aRefusalDoesntSwallowANewerRequest() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        #expect(model.key(space) && model.key(escape) && model.key(space))
        #expect(model.fullScreen && window.toggles == 1)
        try await eventually { window.toggles == 2 && model.native.failed }
        #expect(window.toggles == 2 && model.native.failed && model.fullScreen)
        try await Task.sleep(for: .milliseconds(200))
        #expect(window.toggles == 2)
    }

    /// A completion that arrives late, during the opposite transition, is about a transition
    /// already settled: it must not cancel the one in flight.
    @MainActor @Test func aLateCompletionLeavesTheNewerTransitionAlone() async throws {
        let window = FakeWindow(on: true)
        let (model, _) = openModel(window)
        model.screenWillExit()
        // Only the outside exit's watchdog should fire here; the entry that follows waits.
        model.native.timeout = .seconds(5)
        _ = model.key(space)
        window.on = false
        try await eventually { model.native.phase == .entering }
        // The watchdog settled the exit and started the new entry.
        #expect(model.native.phase == .entering && window.toggles == 1 && model.native.owned)
        model.screenDidExit()
        #expect(model.native.phase == .entering && model.fullScreen && model.native.owned)
        window.on = true
        model.screenDidEnter()
        #expect(model.native.phase == .idle && model.fullScreen && model.native.owned)

        // And the other way round: a late didEnter while our exit runs.
        let other = FakeWindow()
        let (second, _) = openModel(other)
        second.enterFullScreen()
        other.on = true
        try await eventually { second.native.phase == .idle }
        #expect(second.native.phase == .idle && second.native.owned)
        second.leaveFullScreen()
        #expect(second.native.phase == .leaving && other.toggles == 2)
        second.screenDidEnter()
        #expect(second.native.phase == .leaving && !second.fullScreen)
        other.on = false
        second.screenDidExit()
        #expect(second.native.phase == .idle && !second.native.owned && !second.fullScreen)
    }

    /// The user's exit began before our entry reported back: the exit is theirs, and it takes the
    /// item mode with it.
    @MainActor @Test func anOutsideExitOvertakingOurEntryEndsTheMode() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        #expect(model.key(space))
        model.screenWillEnter()
        window.on = true
        model.screenWillExit()
        window.on = false
        model.screenDidExit()
        #expect(!model.fullScreen && !model.native.owned && model.native.phase == .idle && window.toggles == 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!model.fullScreen && window.toggles == 1)
    }

    /// Our slow entry outlived its watchdog after the user had already left the item mode. When it
    /// finally lands, the window is restored once; a later entry the user makes is left alone.
    @MainActor @Test func aLateEntryAfterLeavingIsUndoneOnce() async throws {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        #expect(model.key(space))
        model.screenWillEnter()
        #expect(model.key(escape) && !model.fullScreen)
        try await eventually { model.native.phase == .idle }
        #expect(model.native.phase == .idle && !model.native.owned)
        window.on = true
        model.screenDidEnter()
        #expect(window.toggles == 2 && model.native.phase == .leaving)
        exitCompletes(model, window)
        #expect(!window.on && window.toggles == 2)

        // The same, but the user then goes full screen themselves: theirs to keep.
        let other = FakeWindow()
        let (second, _) = openModel(other)
        #expect(second.key(space))
        second.screenWillEnter()
        #expect(second.key(escape))
        try await eventually { second.native.phase == .idle }
        second.screenWillEnter()
        other.on = true
        second.screenDidEnter()
        #expect(other.on && other.toggles == 1 && !second.native.owned && !second.fullScreen)
    }

    @MainActor @Test func aDeferredFileOpensInTheDeck() {
        let window = FakeWindow()
        let (model, items) = openModel(window)
        let later = makePhoto(40)
        model.requested = later.url
        model.enterFullScreen()
        #expect(model.fullScreen && model.selectedID == items[1].id)
        model.replace(items + [later])
        #expect(model.onStage && !model.fullScreen && model.selectedID == later.id)
    }

    /// Closing the window asks to leave while the window can still be moved.
    @MainActor @Test func closingTheWindowPutsItBack() {
        let window = FakeWindow()
        let (model, _) = openModel(window)
        model.enterFullScreen()
        enterCompletes(model, window)
        model.unlisten()
        model.stop()
        #expect(window.toggles == 2 && !model.fullScreen)

        // An entry still landing when the window closes is undone when it lands.
        let pending = FakeWindow()
        let (second, _) = openModel(pending)
        second.enterFullScreen()
        second.unlisten()
        second.stop()
        #expect(pending.toggles == 1)
        pending.on = true
        second.screenDidEnter()
        #expect(pending.toggles == 2)

        // A window the user made full screen stays that way.
        let theirs = FakeWindow(on: true)
        let (third, _) = openModel(theirs)
        third.enterFullScreen()
        third.unlisten()
        third.stop()
        #expect(theirs.on && theirs.toggles == 0)
    }

    /// A small photo filling the screen already sits past the 4× ceiling: ⌘+ keeps it at fit
    /// instead of shrinking it, and Actual Size still goes to actual pixels.
    @MainActor @Test func zoomingInNeverShrinksAFullScreenPhoto() {
        var metadata = Metadata(kind: .still)
        (metadata.width, metadata.height) = (500, 300)
        let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/small.jpg"), size: 1, modified: nil, created: nil, inode: 7)
        let small = MediaItem(id: "small.jpg", primary: MediaFile(stamp: stamp, metadata: metadata))
        let window = FakeWindow()
        let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck(decode: blank))
        model.screen = window.seam
        model.replace([small])
        model.activate(small)
        model.enterFullScreen()
        model.viewport(card: CGSize(width: 1400, height: 900), canvas: CGSize(width: 1400, height: 900), backing: 2)
        #expect(model.zoom.fitRatio > 4)
        model.zoomBy(1.25)
        #expect(!model.zoom.active && model.zoom.scale == model.zoom.fitRatio)
        model.actualSize()
        #expect(model.zoom.active && model.zoom.scale == 1)
    }
}
