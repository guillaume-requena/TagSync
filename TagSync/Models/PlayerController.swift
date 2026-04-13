import Foundation
import MediaPlayer

/// Manages playback state (who is playing, play/pause).
/// Does NOT publish progress/time — see PlaybackProgress for that.
class PlayerController: ObservableObject {
    static let shared = PlayerController()

    private let player = MPMusicPlayerController.applicationMusicPlayer

    @Published var nowPlayingTitle:   String  = ""
    @Published var nowPlayingArtist:  String  = ""
    @Published var nowPlayingTrackID: String  = ""
    @Published var isPlaying:         Bool    = false
    @Published var isActive:          Bool    = false
    @Published var showNowPlaying:    Bool    = false
    @Published var upNextQueue:       [Track] = []

    /// The canonical ordered list the user is browsing (used to resume after Up Next).
    private var baseQueue: [Track] = []

    private init() {
        player.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackStateChanged),
            name: .MPMusicPlayerControllerPlaybackStateDidChange, object: player)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nowPlayingItemChanged),
            name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
    }

    deinit {
        player.endGeneratingPlaybackNotifications()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: – Up Next

    func addToUpNext(_ track: Track) {
        guard !upNextQueue.contains(where: { $0.id == track.id }) else { return }
        upNextQueue.append(track)
    }

    func removeFromUpNext(at offsets: IndexSet) {
        upNextQueue.remove(atOffsets: offsets)
    }

    // MARK: – Playback

    /// Start playing `track` from the given `queue`.
    /// Saves the queue as the base for resuming after Up Next tracks.
    func play(track: Track, in queue: [Track]) {
        baseQueue = queue
        _startPlayback(track: track, orderedQueue: queue)
    }

    /// Internal playback — does NOT overwrite baseQueue.
    private func _startPlayback(track: Track, orderedQueue: [Track]) {
        let library = MusicLibrary.shared
        let startIndex = orderedQueue.firstIndex(where: { $0.id == track.id }) ?? 0

        // Cap queue to 400 tracks (current + ahead + wrap-around from start).
        // Building MPMediaItemCollection with thousands of items on the main thread
        // causes noticeable lag — 400 is plenty for any real session.
        let maxQueue = 400
        let ahead    = Array(orderedQueue[startIndex...])
        let before   = Array(orderedQueue[..<startIndex])
        let reordered: [Track]
        if ahead.count >= maxQueue {
            reordered = Array(ahead.prefix(maxQueue))
        } else {
            reordered = ahead + Array(before.prefix(maxQueue - ahead.count))
        }

        let items = reordered.compactMap { library.mediaItem(for: $0) }
        guard !items.isEmpty else { return }

        player.setQueue(with: MPMediaItemCollection(items: items))
        player.play()

        nowPlayingTitle   = track.title
        nowPlayingArtist  = track.artist
        nowPlayingTrackID = track.id
        isPlaying = true
        isActive  = true
        PlaybackProgress.shared.reset()
    }

    func togglePlayPause() {
        player.playbackState == .playing ? player.pause() : player.play()
    }

    /// Skip to next — consumes Up Next first, then continues base queue.
    func skipToNext() {
        if let nextTrack = upNextQueue.first {
            upNextQueue.removeFirst()
            // Find where we currently are in the base queue
            let currentIdx   = baseQueue.firstIndex(where: { $0.id == nowPlayingTrackID }) ?? -1
            let restOfBase   = currentIdx + 1 < baseQueue.count
                ? Array(baseQueue[(currentIdx + 1)...])
                : []
            // Build: next Up Next track → remaining Up Next → rest of base queue
            let combined = [nextTrack] + upNextQueue + restOfBase
            _startPlayback(track: nextTrack, orderedQueue: combined)
            // baseQueue stays intact so subsequent skips keep working
        } else {
            player.skipToNextItem()
        }
    }

    func skipToPrevious() { player.skipToPreviousItem() }

    // MARK: – Notifications

    @objc private func playbackStateChanged() {
        DispatchQueue.main.async { self.isPlaying = self.player.playbackState == .playing }
    }

    @objc private func nowPlayingItemChanged() {
        DispatchQueue.main.async {
            guard let item = self.player.nowPlayingItem else { return }
            self.nowPlayingTitle   = item.title  ?? ""
            self.nowPlayingArtist  = item.artist ?? ""
            self.nowPlayingTrackID = String(item.persistentID)
            PlaybackProgress.shared.reset()
        }
    }
}
