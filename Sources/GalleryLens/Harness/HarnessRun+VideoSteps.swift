#if DEBUG
import AppKit
import AVKit
import MediaIndex

extension HarnessRun {
    /// Exercise the viewer with Sample from scripts/fixtures.swift. Timings describe the
    /// main thread's availability, not frames actually delivered by the compositor.
    func videoSteps() async throws {
        let items = model.filtered
        guard items.count >= 3, let i = items.indices.first(where: { i in
            items[i].kind == .video && items[(i + items.count - 1) % items.count].kind == .still &&
                items[(i + items.count - 2) % items.count].kind == .still
        }) else { print("Need two stills followed by a video"); exit(18) }
        model.activate(items[(i + items.count - 1) % items.count])
        try await Task.sleep(for: .seconds(1))
        for direction in [1, -1, -1, 1, 1, -1, -1, 1, 1, -1, -1, 1, 1, -1, -1, 1] {
            let from = model.selected?.kind
            let start = CACurrentMediaTime()
            model.step(direction)
            let direct = CACurrentMediaTime() - start
            var previous = start, worst: Double = 0, at: Double = 0, longest: Double = 0
            while previous - start < 0.9 {
                try await Task.sleep(for: .milliseconds(2))
                let now = CACurrentMediaTime()
                let gap = now - previous
                if previous - start < 0.35, gap > worst { worst = gap; at = previous - start }
                longest = max(gap, longest)
                previous = now
            }
            print("Step", from?.rawValue ?? "?", "to", model.selected?.kind.rawValue ?? "?",
                  "synchronous ms", Int(direct * 1000), "peak first 350 ms", Int(worst * 1000),
                  "at", Int(at * 1000), "overall", Int(longest * 1000))
            if model.selected?.kind == .video {
                guard model.playback.ready, let player = model.playback.player, player.currentTime().seconds > 0
                else { print("Video did not start"); exit(19) }
                guard let root = model.window?.contentView, displays(player, in: root)
                else { print("Missing first frame"); exit(21) }
            } else if model.playback.player != nil { print("Video still attached"); exit(20) }
        }

        // Pausing during the slide must survive the arrival of AVKit.
        model.step(1)
        model.playback.toggle()
        try await Task.sleep(for: .milliseconds(900))
        guard let paused = model.playback.player, paused.timeControlStatus == .paused,
              paused.currentTime().seconds < 0.1 else { print("Early pause lost"); exit(22) }
        model.playback.toggle()
        try await Task.sleep(for: .milliseconds(400))
        guard paused.currentTime().seconds > 0 else { print("Resume failed"); exit(23) }
        model.step(-1)
        model.startSlideshow()
        model.slideshow?.toggle()
        model.step(1)
        try await Task.sleep(for: .milliseconds(900))
        guard let slide = model.playback.player, slide.timeControlStatus == .paused,
              slide.currentItem?.forwardPlaybackEndTime.seconds == 10 else { print("Slideshow settings lost"); exit(24) }
        model.endSlideshow()
        guard slide.currentItem?.forwardPlaybackEndTime.isValid == false else { exit(25) }
        print("Video frames, pause, resume and slideshow limits passed")
    }

    private func displays(_ player: AVPlayer, in view: NSView) -> Bool {
        if let video = view as? AVPlayerView, video.player === player { return video.isReadyForDisplay }
        return view.subviews.contains { displays(player, in: $0) }
    }
}
#endif
