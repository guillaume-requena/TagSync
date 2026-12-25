import Foundation
import MediaPlayer
import UIKit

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
    /// What the player will play after the current track, in the list it was started from
    /// (the « Puis, dans la liste » part of À suivre). Capped: nobody scrolls 400 rows ahead.
    @Published private(set) var laterInList: [Track] = []

    /// The canonical ordered list the user is browsing (used to resume after Up Next).
    private var baseQueue: [Track] = []
    /// IDs of the queue actually handed to the system player (to rebuild it after a relaunch).
    private var playerQueueIDs: [String] = []

    private init() {
        player.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackStateChanged),
            name: .MPMusicPlayerControllerPlaybackStateDidChange, object: player)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nowPlayingItemChanged),
            name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
        // Leaving the app: remember where we are, in case iOS ends the app while it's away.
        NotificationCenter.default.addObserver(
            self, selector: #selector(saveState),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    deinit {
        player.endGeneratingPlaybackNotifications()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: – Up Next

    func addToUpNext(_ track: Track) {
        guard !upNextQueue.contains(where: { $0.id == track.id }) else { return }
        upNextQueue.append(track)
        refreshLaterInList()
        saveState()
    }

    func removeFromUpNext(at offsets: IndexSet) {
        upNextQueue.remove(atOffsets: offsets)
        refreshLaterInList()
        saveState()
    }

    func moveUpNext(from offsets: IndexSet, to destination: Int) {
        upNextQueue.move(fromOffsets: offsets, toOffset: destination)
        saveState()
    }

    /// Plays a track further down the list now: the player jumps to it inside the same queue,
    /// so what follows it stays the list's order.
    func jump(toLater track: Track) {
        guard let item = MusicLibrary.shared.mediaItem(for: track) else { return }
        player.nowPlayingItem = item
        player.play()
    }

    /// Reads the system player's queue from just after the current track. Tracks you added by
    /// hand are listed above it already, so they are left out here.
    private func refreshLaterInList() {
        let library = MusicLibrary.shared
        let index = player.indexOfNowPlayingItem
        guard index != NSNotFound, index + 1 < playerQueueIDs.count else {
            if !laterInList.isEmpty { laterInList = [] }
            return
        }
        let added = Set(upNextQueue.map(\.id))
        var seen: Set<String> = [nowPlayingTrackID]
        let later = playerQueueIDs[(index + 1)...]
            .filter { !added.contains($0) && seen.insert($0).inserted }
            .prefix(200)
            .compactMap { library.tracksById[$0] }
        if later.map(\.id) != laterInList.map(\.id) { laterInList = later }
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
        playerQueueIDs = reordered.filter { library.mediaItem(for: $0) != nil }.map(\.id)

        nowPlayingTitle   = track.title
        nowPlayingArtist  = track.artist
        nowPlayingTrackID = track.id
        isPlaying = true
        isActive  = true
        PlaybackProgress.shared.reset()
        refreshLaterInList()
        saveState()
        NowPlayingShare.publish()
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
        DispatchQueue.main.async {
            self.isPlaying = self.player.playbackState == .playing
            if !self.isPlaying { self.saveState() }   // paused: keep the exact position
            NowPlayingShare.publish()
        }
    }

    @objc private func nowPlayingItemChanged() {
        DispatchQueue.main.async {
            guard let item = self.player.nowPlayingItem else { return }
            self.nowPlayingTitle   = item.title  ?? ""
            self.nowPlayingArtist  = item.artist ?? ""
            self.nowPlayingTrackID = String(item.persistentID)
            PlaybackProgress.shared.reset()
            self.refreshLaterInList()
            self.saveState()
            NowPlayingShare.publish()
        }
    }

    // MARK: – Resume after iOS ended the app

    /// What was playing, so a relaunch comes back paused at the same place, with the same
    /// list and Up Next (iOS ends a paused app in the background whenever it wants memory).
    private struct SavedState: Codable {
        var current: String
        var time: Double
        var playerQueue: [String]
        var baseQueue: [String]
        var upNext: [String]
    }

    private static let savedKey = "playerState"
    /// While the restored track is being put back at its position: don't save position 0 over it.
    private var restoring = false

    @objc func saveState() {
        guard isActive, !restoring, !nowPlayingTrackID.isEmpty else { return }
        let state = SavedState(current: nowPlayingTrackID,
                               time: max(player.currentPlaybackTime.isFinite ? player.currentPlaybackTime : 0, 0),
                               playerQueue: playerQueueIDs,
                               baseQueue: baseQueue.map(\.id),
                               upNext: upNextQueue.map(\.id))
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.savedKey)
        }
    }

    /// Called once the library is loaded: puts the last track back in the player, paused.
    func restoreSavedState() {
        guard !isActive, player.nowPlayingItem == nil,
              let data = UserDefaults.standard.data(forKey: Self.savedKey),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        let library = MusicLibrary.shared
        let tracks = { (ids: [String]) in ids.compactMap { library.tracksById[$0] } }
        guard let track = library.tracksById[state.current],
              let currentItem = library.mediaItem(for: track) else { return }

        var queue = tracks(state.playerQueue)
        if !queue.contains(where: { $0.id == track.id }) { queue.insert(track, at: 0) }
        let items = queue.compactMap { library.mediaItem(for: $0) }
        player.setQueue(with: MPMediaItemCollection(items: items))
        player.nowPlayingItem = currentItem
        playerQueueIDs = queue.filter { library.mediaItem(for: $0) != nil }.map(\.id)
        baseQueue   = tracks(state.baseQueue)
        upNextQueue = tracks(state.upNext)

        nowPlayingTitle   = track.title
        nowPlayingArtist  = track.artist
        nowPlayingTrackID = track.id
        isPlaying = false
        isActive  = true
        restoring = true
        NowPlayingShare.publish()

        player.prepareToPlay { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.restoring = false
                guard self.player.nowPlayingItem?.persistentID == currentItem.persistentID else { return }
                let duration = currentItem.playbackDuration
                self.player.currentPlaybackTime = duration > 0 ? min(state.time, max(duration - 1, 0)) : state.time
                PlaybackProgress.shared.refresh()
                self.refreshLaterInList()
            }
        }
    }
}
