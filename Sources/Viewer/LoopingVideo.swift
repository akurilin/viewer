import AVFoundation

/// Keep the same item and player so the controls, mute state and playback speed
/// survive each loop. Seeking without calling play also respects a manual pause.
final class LoopingVideo {
    let player: AVPlayer
    private let endObserver: NSObjectProtocol

    init(item: AVPlayerItem, muted: Bool) {
        let player = AVPlayer(playerItem: item)
        self.player = player
        player.isMuted = muted
        player.actionAtItemEnd = .none
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(endObserver)
        player.pause()
    }
}
