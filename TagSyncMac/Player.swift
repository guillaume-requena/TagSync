import AVFoundation
import Observation

/// Plays the audio files straight from disk and moves on to the next track of the list
/// it was started from.
@MainActor
@Observable
final class Player {
    static let shared = Player()

    private(set) var current: Track?
    private(set) var isPlaying = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    var errorMessage: String?

    /// Where a preview starts (0 = beginning). DJs often skip the intro.
    var startFraction: Double = 0
    var autoAdvance = true

    private var queue: [Track] = []
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    private init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                      queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds
                if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
                if let item = self.player.currentItem, item.status == .failed, self.isPlaying {
                    self.isPlaying = false
                    self.errorMessage = "Lecture impossible : \(item.error?.localizedDescription ?? "fichier illisible")"
                }
            }
        }
    }

    var progress: Double { duration > 0 ? min(time / duration, 1) : 0 }

    func play(_ track: Track, in list: [Track]) {
        queue = list.filter(\.playable)
        start(track)
    }

    private func start(_ track: Track) {
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "Fichier introuvable : \(track.title)"
            return
        }
        errorMessage = nil
        Task { @MainActor in await Covers.shared.lookup(track) }   // no cover in the file? look online
        let item = AVPlayerItem(url: url)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackEnded() }
        }
        player.replaceCurrentItem(with: item)
        current = track
        time = 0
        duration = Double(track.duration)
        if startFraction > 0, track.duration > 0 {
            player.seek(to: CMTime(seconds: Double(track.duration) * startFraction, preferredTimescale: 600))
        }
        player.play()
        isPlaying = true
    }

    private func trackEnded() {
        if autoAdvance, next() { return }
        isPlaying = false
    }

    func togglePlay() {
        guard current != nil else { return }
        if isPlaying { player.pause() } else { player.play() }
        isPlaying.toggle()
    }

    @discardableResult
    func next() -> Bool {
        guard let current, let i = queue.firstIndex(where: { $0.id == current.id }), i + 1 < queue.count
        else { return false }
        start(queue[i + 1])
        return true
    }

    func previous() {
        guard let current else { return }
        if time > 3 { seek(to: 0); return }
        if let i = queue.firstIndex(where: { $0.id == current.id }), i > 0 { start(queue[i - 1]) }
        else { seek(to: 0) }
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        let t = max(0, min(fraction, 0.999)) * duration
        time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ seconds: Double) {
        guard duration > 0 else { return }
        seek(to: (time + seconds) / duration)
    }

    /// The list the player is walking through was edited (e.g. playlist reordered).
    func updateQueue(_ list: [Track]) {
        guard current != nil else { return }
        queue = list.filter(\.playable)
    }
}
