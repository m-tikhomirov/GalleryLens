import AVFoundation
import MediaIndex
import Observation
import Photos

enum PlayerKind {
    case none, live, video, audio
    init(_ kind: Kind) {
        switch kind {
        case .live: self = .live
        case .video: self = .video
        case .audio: self = .audio
        default: self = .none
        }
    }
}

@Observable @MainActor final class Playback {
    private(set) var item: MediaItem?
    private(set) var player: AVPlayer?
    private(set) var ready = false
    private(set) var livePhoto: PHLivePhoto?
    private(set) var playingLive = false
    var muted = false { didSet { player?.isMuted = muted } }
    @ObservationIgnored private var request: PHLivePhotoRequestID?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var failureToken: NSObjectProtocol?
    @ObservationIgnored private var endToken: NSObjectProtocol?
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var videoStart: Task<Void, Never>?
    @ObservationIgnored private var startPaused = false
    @ObservationIgnored var videoLimit: CMTime = .invalid {
        didSet { player?.currentItem?.forwardPlaybackEndTime = videoLimit }
    }
    @ObservationIgnored var ended: (() -> Void)?
    @ObservationIgnored var failed: ((MediaItem) -> Void)?

    func present(_ item: MediaItem, muted: Bool, moving: Bool = false) {
        guard item != self.item else {
            if self.muted != muted { self.muted = muted }
            return
        }
        stop(moving: moving)
        self.muted = muted
        self.item = item
        if moving, item.kind == .video {
            // The poster rides the card through the fast part of the spring. A video
            // passed over by repeated steps never allocates a player or native controls.
            videoStart = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
                guard let self, !Task.isCancelled, self.item == item else { return }
                videoStart = nil
                startPlayer(item.url)
            }
        } else if [.video, .audio].contains(PlayerKind(item.kind)) { startPlayer(item.url) }
    }

    func stop(moving: Bool = false) {
        stopLive()
        clearPlayer(retiring: moving && item?.kind == .video)
        item = nil
    }

    private func clearPlayer(retiring: Bool = false) {
        videoStart?.cancel()
        videoStart = nil
        player?.pause()
        status?.invalidate()
        status = nil
        // For a departing video the native view owns the paused player until it
        // detaches. Replacing the item here would tear down its output mid-slide.
        if !retiring { player?.replaceCurrentItem(with: nil) }
        player = nil
        startPaused = false
        videoLimit = .invalid
        ready = false
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
        endToken = nil
        if let failureToken { NotificationCenter.default.removeObserver(failureToken) }
        failureToken = nil
    }

    func playLive() {
        guard let item, let motion = item.motion, !playingLive else { return }
        playingLive = true
        if item.pairing != .identifier { startPlayer(motion.url); return }
        let token = generation
        request = PHLivePhoto.request(withResourceFileURLs: item.urls, placeholderImage: nil,
                                      targetSize: CGSize(width: 2304, height: 2304), contentMode: .aspectFit) { [weak self] photo, info in
            guard info[PHLivePhotoInfoIsDegradedKey] as? Bool != true else { return }
            Task { @MainActor in
                guard let self, self.generation == token, self.playingLive else { return }
                self.request = nil
                if let photo { self.livePhoto = photo }
                else { self.startPlayer(motion.url) }
            }
        }
    }

    func stopLive() {
        generation = UUID()
        if let request { PHLivePhoto.cancelRequest(withRequestID: request) }
        request = nil
        livePhoto = nil
        playingLive = false
        if item?.kind == .live { clearPlayer() }
    }

    /// A pause or resume during a step also applies to the player about to arrive.
    func setVideoPaused(_ paused: Bool) {
        if videoStart != nil { startPaused = paused }
        else if paused { player?.pause() }
        else { player?.play() }
    }

    func toggle() {
        if item?.kind == .live {
            if playingLive { stopLive() } else { playLive() }
        } else if videoStart != nil {
            startPaused.toggle()
        } else if let player {
            if player.timeControlStatus == .paused {
                if let current = player.currentItem, current.currentTime() >= current.duration { player.seek(to: .zero) }
                player.play()
            } else { player.pause() }
        }
    }

    private func playbackFailed(_ token: UUID) {
        guard generation == token, let item else { return }
        if playingLive { stopLive() }
        else { failed?(item) }
    }

    private func startPlayer(_ url: URL) {
        let current = AVPlayerItem(url: url)
        if videoLimit.isValid { current.forwardPlaybackEndTime = videoLimit }
        let next = AVPlayer(playerItem: current)
        player = next
        next.isMuted = muted
        let token = generation
        endToken = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                            object: current, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if self.playingLive { self.stopLive() } else { self.ended?() }
            }
        }
        failureToken = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                                object: current, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.playbackFailed(token) }
        }
        status = current.observe(\.status, options: [.initial, .new]) { [weak self] current, _ in
            if current.status == .readyToPlay {
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.ready = true
                }
            } else if current.status == .failed {
                Task { @MainActor in self?.playbackFailed(token) }
            }
        }
        if !startPaused { next.play() }
    }
}
