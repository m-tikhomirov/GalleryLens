import AVFoundation
import MediaIndex
import Observation

@MainActor @Observable final class Preview {
    static let shared = Preview()
    private(set) var item: MediaItem?
    private(set) var player: AVPlayer?
    private weak var owner: ViewerModel?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var token: NSObjectProtocol?

    func start(_ item: MediaItem, owner: ViewerModel) {
        guard !owner.onStage, !owner.shortcuts, !owner.scrolling, item.kind == .video || item.kind == .live else { return }
        if self.owner === owner && self.item == item { return }
        stop()
        self.owner = owner
        self.item = item
        pending = Task { [weak self, weak owner] in
            try? await Task.sleep(for: .milliseconds(180))
            guard let self, let owner, !Task.isCancelled, !owner.onStage, !owner.shortcuts, !owner.scrolling else { return }
            let media = AVPlayerItem(url: item.motion?.url ?? item.url)
            let preview = AVPlayer(playerItem: media)
            preview.isMuted = true
            player = preview
            token = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                           object: media, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.item == item else { return }
                    self.player?.seek(to: .zero)
                    self.player?.play()
                }
            }
            preview.play()
        }
    }

    func current(_ item: MediaItem, owner: ViewerModel) -> AVPlayer? {
        self.owner === owner && self.item == item ? player : nil
    }

    func stop(owner: ViewerModel? = nil, item: MediaItem? = nil) {
        guard owner == nil || owner === self.owner, item == nil || self.item == item else { return }
        pending?.cancel()
        pending = nil
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        self.owner = nil
        self.item = nil
    }
}
