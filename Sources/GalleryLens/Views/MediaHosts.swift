import AVKit
import PhotosUI
import SwiftUI

/// AVPlayerItem can be ready to play before AVKit has a picture to display. Keep
/// the poster over the native surface until that particular surface has a frame.
struct VideoUnderPoster<Poster: View>: View {
    let player: AVPlayer
    let hdr: Bool
    let controls: Bool
    let doubleClick: () -> Void
    let steppingAway: () -> Bool
    @ViewBuilder let poster: Poster
    @State private var displaying = false

    var body: some View {
        ZStack {
            VideoHost(player: player, hdr: hdr, controls: controls, doubleClick: doubleClick,
                      steppingAway: steppingAway, displayChanged: { ready in
                          guard displaying != ready else { return }
                          withAnimation(ready ? .easeOut(duration: 0.3) : nil) { displaying = ready }
                      })
                .background(Color.black)
            if !displaying {
                poster
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

/// A video on the stage, with AVKit's floating controls (Liquid Glass on macOS 26).
/// AVPlayerView keeps HLG and Dolby Vision in extended dynamic range and applies the
/// track's rotation itself.
struct VideoHost: NSViewRepresentable {
    let player: AVPlayer
    /// Settings → Show HDR. Off keeps HLG and Dolby Vision in standard range.
    let hdr: Bool
    /// The slideshow shows the picture alone; the stage gets AVKit's floating controls.
    var controls = true
    /// A double click on the picture, outside AVKit's controls: the viewer's full screen.
    /// AVKit's own full-screen button stays hidden, so there is only one full screen.
    var doubleClick: (() -> Void)?
    let steppingAway: () -> Bool
    let displayChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = controls ? .floating : .none
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = true
        view.preferredDisplayDynamicRange = hdr ? .high : .standard
        let recognizer = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked))
        recognizer.numberOfClicksRequired = 2
        recognizer.delaysPrimaryMouseButtonEvents = false
        recognizer.delegate = context.coordinator
        view.addGestureRecognizer(recognizer)
        context.coordinator.action = doubleClick
        context.coordinator.controls = controls
        context.coordinator.steppingAway = steppingAway
        context.coordinator.displayChanged = displayChanged
        context.coordinator.attach(player, to: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        context.coordinator.action = doubleClick
        context.coordinator.controls = controls
        context.coordinator.steppingAway = steppingAway
        context.coordinator.displayChanged = displayChanged
        let style: AVPlayerViewControlsStyle = controls ? .floating : .none
        if view.controlsStyle != style { view.controlsStyle = style }
        let range: AVDisplayDynamicRange = hdr ? .high : .standard
        if view.preferredDisplayDynamicRange != range { view.preferredDisplayDynamicRange = range }
        if view.player !== player { context.coordinator.attach(player, to: view) }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        let departing = coordinator.steppingAway?() == true
        coordinator.detach()
        if departing { RetiredVideoSurface.shared.hold(view) }
        else { view.player = nil }
    }

    @MainActor final class Coordinator: NSObject, NSGestureRecognizerDelegate {
        var action: (() -> Void)?
        var controls = true
        var steppingAway: (() -> Bool)?
        var displayChanged: ((Bool) -> Void)?
        private var observation: NSKeyValueObservation?
        private weak var watched: AVPlayerView?

        func attach(_ player: AVPlayer, to view: AVPlayerView) {
            observation?.invalidate()
            watched = view
            view.player = player
            observation = view.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self, weak player] view, _ in
                // AVKit can report during a view update or after a newer host took
                // over. Publish outside that update and verify the attachment.
                Task { @MainActor [weak self, weak view, weak player] in
                    guard let self, let view, let player, watched === view, view.player === player else { return }
                    displayChanged?(view.isReadyForDisplay)
                }
            }
        }

        func detach() {
            observation?.invalidate()
            observation = nil
            watched = nil
            displayChanged = nil
            steppingAway = nil
            action = nil
        }

        @objc func clicked() { action?() }

        /// Double clicks on AVKit's own controls belong to them; anywhere else on the picture
        /// is ours. The hit view decides, not a fixed strip, so a short movie or the bare video
        /// beside the controls still answers.
        func gestureRecognizer(_ recognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
            guard controls, let view = recognizer.view, let parent = view.superview else { return true }
            var hit = view.hitTest(parent.convert(event.locationInWindow, from: nil))
            while let current = hit, current !== view {
                if current is NSControl || String(describing: type(of: current)).localizedCaseInsensitiveContains("control") {
                    return false
                }
                hit = current.superview
            }
            return true
        }
    }
}

/// AVKit can dismantle its controls and video output synchronously on detachment.
@MainActor private final class RetiredVideoSurface {
    static let shared = RetiredVideoSurface()
    private var surface: AVPlayerView?
    private var release: Task<Void, Never>?

    /// SwiftUI removes the paused view from the card immediately. Keep at most one
    /// detached surface briefly so its cleanup falls beyond the main card movement.
    func hold(_ view: AVPlayerView) {
        release?.cancel()
        surface?.player = nil
        surface = view
        release = Task {
            try? await Task.sleep(for: .milliseconds(460))
            guard !Task.isCancelled else { return }
            surface?.player = nil
            surface = nil
            release = nil
        }
    }
}

/// Live Photo motion played through AVFoundation when Photos can't assemble the pair:
/// just the picture, filling the card, no controls.
struct MotionHost: NSViewRepresentable {
    let player: AVPlayer

    final class Surface: NSView {
        fileprivate let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

/// A Live Photo played once by Photos, over its own still. Ends the playback session when
/// Photos finishes, unless a newer photo has replaced this one in the meantime.
struct LivePhotoHost: NSViewRepresentable {
    let photo: PHLivePhoto
    let muted: Bool
    let ended: (PHLivePhoto) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .aspectFill
        view.delegate = context.coordinator
        // The card already carries the viewer's own Live badge.
        view.livePhotoBadgeView?.isHidden = true
        return view
    }

    func updateNSView(_ view: PHLivePhotoView, context: Context) {
        let coordinator = context.coordinator
        coordinator.ended = ended
        view.isMuted = muted
        guard coordinator.photo !== photo else { return }
        coordinator.photo = photo
        view.livePhoto = photo
        view.startPlayback(with: .full)
    }

    static func dismantleNSView(_ view: PHLivePhotoView, coordinator: Coordinator) {
        coordinator.photo = nil
        view.stopPlayback()
        view.delegate = nil
    }

    @MainActor final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var photo: PHLivePhoto?
        var ended: ((PHLivePhoto) -> Void)?

        nonisolated func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            MainActor.assumeIsolated {
                guard let photo, livePhotoView.livePhoto === photo else { return }
                ended?(photo)
            }
        }
    }
}
