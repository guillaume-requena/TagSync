import Foundation
import MediaPlayer
import Combine

/// Tracks playback position only — observed exclusively by MiniPlayerView and NowPlayingView.
/// Kept separate from PlayerController so that the 0.5-second timer tick
/// does NOT force every track row to re-render.
class PlaybackProgress: ObservableObject {
    static let shared = PlaybackProgress()

    @Published var currentTime: TimeInterval = 0
    @Published var duration:    TimeInterval = 0

    private let player = MPMusicPlayerController.applicationMusicPlayer
    private var timer: AnyCancellable?

    private init() {
        timer = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        currentTime = player.currentPlaybackTime
        duration    = player.nowPlayingItem?.playbackDuration ?? 0
    }

    func reset() {
        currentTime = 0
        duration    = player.nowPlayingItem?.playbackDuration ?? 0
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        player.currentPlaybackTime = fraction * duration
        currentTime = player.currentPlaybackTime
    }

    func skip(by seconds: TimeInterval) {
        guard duration > 0 else { return }
        let newTime = max(0, min(duration, currentTime + seconds))
        player.currentPlaybackTime = newTime
        currentTime = newTime
    }
}
