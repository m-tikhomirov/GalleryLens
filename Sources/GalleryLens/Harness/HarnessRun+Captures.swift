#if DEBUG
import AppKit
import MediaIndex
import SwiftUI

extension HarnessRun {
    func carousel() async throws {
        // A photo known to be readable: an unreadable one goes to Open With, not the stage.
        guard let first = model.items.first(where: { ($0.kind == .live || $0.kind == .still) && !model.failed($0) }) else {
            print("No readable photo to open")
            exit(15)
        }
        model.activate(first)
        try await snap("first")
        if let portrait = model.filtered.first(where: { $0.kind != .video && $0.aspect < 1 }) {
            model.show(portrait)
            try await snap("portrait")
        }
        model.step(1)
        if let landscape = model.filtered.first(where: { $0.kind != .video && $0.aspect > 1.45 }) {
            model.show(landscape)
        }
        try await snap("wide")
        model.startSlideshow()
        try await snap("playing")
        model.slideshow?.toggle()
        model.finishDrag(CGSize(width: 120, height: 0))
        try await snap("paused")
        model.endSlideshow()
        model.preferences.info = true
        try await snap("info")
        model.preferences.info = false
        // Full screen: chrome on arrival, gone after 2 s idle, then a paused show.
        model.enterFullScreen()
        try await snap("full")
        try await Task.sleep(for: .milliseconds(2400))
        try await snap("full-idle")
        model.startSlideshow()
        model.slideshow?.toggle()
        try await snap("full-paused")
        model.endSlideshow()
        model.leaveFullScreen()
        model.window?.setContentSize(CGSize(width: 860, height: 600))
        try await snap("compact")
        NSApp.terminate(nil)
        return
    }

    func captures() async throws {
        try await Task.sleep(for: .milliseconds(1100))
        try await snap("gallery")
        if !model.items.isEmpty {
            try await captureHover()
            try await captureSections()
        }
        try await captureShortcuts()
        try await captureSettings()
        try await captureStage()
        try await captureOpened()
        try await captureSlideshow()
    }

    /// A tile hovered. GALLERYLENS_HOVER=<file name> picks it, and then the narrowest window
    /// comes too, for long labels.
    private func captureHover() async throws {
        let named = environment["GALLERYLENS_HOVER"].flatMap { name in model.items.first { $0.name == name } }
        model.hoveredID = named?.id ?? model.items.dropFirst().first?.id
        try await snap("hover")
        if let named, let window = model.window {
            let size = window.frame.size
            window.setContentSize(CGSize(width: 860, height: 600))
            try await Task.sleep(for: .milliseconds(300))
            model.select(named, scroll: true)
            model.hoveredID = named.id
            try await Task.sleep(for: .milliseconds(700))
            try await snap("hover-narrow")
            // The seek's rest came in between: the capture is of nothing if it let the tile down.
            guard model.isHovered(named.id) else { print("Hover lost before hover-narrow"); exit(16) }
            window.setContentSize(size)
        }
        model.hoveredID = nil
    }

    /// Each section showing besides the gallery, then back to the gallery.
    private func captureSections() async throws {
        for filter in Filter.allCases.dropFirst() where model.visible(filter) {
            model.setFilter(filter)
            try await snap(filter.rawValue)
        }
        model.setFilter(.gallery)
    }

    /// The shortcuts sheet, at the window's size and at the smallest.
    private func captureShortcuts() async throws {
        model.shortcuts = true
        try await snap("shortcuts")
        model.shortcuts = false
        // The sheet at the smallest window: its columns scroll there rather than spill out.
        if let window = model.window, let size = window.contentView?.frame.size {
            window.setContentSize(CGSize(width: 860, height: 600))
            model.shortcuts = true
            try await snap("shortcuts-compact")
            model.shortcuts = false
            window.setContentSize(size)
        }
    }

    /// Settings, as its scene shows it, in a window of its own: the Settings menu action
    /// reaches no scene from here.
    private func captureSettings() async throws {
        let settings = NSWindow(contentViewController: NSHostingController(rootView: ViewerSettings(preferences: model.preferences)))
        settings.appearance = model.window?.effectiveAppearance
        SnapshotHarness.hide(settings)
        settings.orderFront(nil)
        try await Task.sleep(for: .milliseconds(900))
        let file = try frame("settings")
        guard let view = settings.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(4) }
        try data.write(to: file, options: .atomic)
        print("settings", model.items.count)
        settings.close()
    }

    /// A Live Photo (its info, motion and actual size), a portrait video (in full screen, and
    /// idle there) and an HDR photo, on stage.
    private func captureStage() async throws {
        // An opened Live Photo is "live-photo": "Live" is its section's frame.
        for kind in ["live-photo","portrait-video","hdr"] {
            guard let item = model.items.first(where: {
                switch kind {
                case "live-photo": $0.kind == .live
                case "portrait-video": $0.kind == .video && $0.aspect < 1
                default: $0.kind != .video && $0.metadata.hdr
                }
            }) else { continue }
            model.show(item)
            try await snap(kind)
            if kind == "portrait-video" {
                print("Video", model.playback.ready, model.playback.player?.currentTime().seconds ?? -1)
                model.enterFullScreen()
                try await snap("full-video")
                try await Task.sleep(for: .milliseconds(2400))
                try await snap("full-video-idle")
                model.leaveFullScreen()
            }
            if kind == "live-photo" {
                model.preferences.info = true
                try await snap("info")
                model.preferences.info = false
                model.playback.playLive()
                try await snap("motion")
                print("Motion", model.playback.livePhoto != nil, model.playback.ready)
                model.playback.stopLive()
                model.actualSize()
                try await snap("zoom")
                model.fit()
            }
        }
    }

    /// Music, documents and other files, open in the deck.
    private func captureOpened() async throws {
        for kind in [Kind.document, .audio, .other] {
            guard let item = model.items.first(where: { $0.kind == kind && !model.failed($0) }) else { continue }
            model.closeStage()
            model.activate(item)
            try await Task.sleep(for: .milliseconds(900))
            try await snap("open-\(kind.rawValue)")
        }
    }

    /// A day's slideshow, playing and paused.
    private func captureSlideshow() async throws {
        model.closeStage()
        model.setFilter(.gallery)
        if let day = model.items.first?.day, !model.slides(day: day).isEmpty {
            model.startSlideshow(day: day)
            try await snap("slideshow")
            model.slideshow?.toggle()
            try await snap("paused")
            model.endSlideshow()
            model.closeStage()
        }
    }

    func playback() async throws {
        let videos = model.items.filter { $0.kind == .video && ($0.metadata.duration ?? 0) > 11 }
        guard videos.count >= 2, model.preferences.videos == .firstTen else { exit(10) }
        model.setFilter(.videos)
        model.select(videos[0])
        model.startSlideshow()
        try await Task.sleep(for: .seconds(2))
        model.slideshow?.toggle()
        guard let time = model.playback.player?.currentTime().seconds, time > 0 else { exit(11) }
        try await Task.sleep(for: .seconds(1))
        guard let next = model.playback.player?.currentTime().seconds, abs(next - time) < 0.1 else { exit(12) }
        model.slideshow?.toggle()
        for _ in 0..<24 where model.selected != videos[1] {
            try await Task.sleep(for: .milliseconds(500))
            print("Playback test", model.position, model.playback.player?.currentTime().seconds ?? -1,
                  model.playback.player?.currentItem?.forwardPlaybackEndTime.seconds ?? -1,
                  model.playback.player?.rate ?? -1)
        }
        guard model.selected == videos[1] else { exit(13) }
        model.endSlideshow()
        guard model.selected == videos[1], model.onStage else { exit(14) }
        print("Video pause, resume, ten-second cutoff and return passed")
    }

    func route(to other: String) async throws {
        let router = Router.shared
        guard let root = model.folder, router.windows.count == 1 else { exit(5) }
        router.route(URL(fileURLWithPath: other))
        try await Task.sleep(for: .seconds(2))
        guard router.windows.count == 2 else { exit(6) }
        router.route(root)
        try await Task.sleep(for: .milliseconds(500))
        print("Returned", router.windows.count, NSApp.isActive, NSApp.keyWindow === model.window, NSApp.orderedWindows.first === model.window)
        guard router.windows.count == 2, NSApp.orderedWindows.first === model.window else { exit(7) }
        print("Routing OK")
    }
}
#endif
