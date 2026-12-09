import AppKit
import AVFoundation
import MediaPlayer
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

    /// The list the current track was started from: the player walks through it.
    private(set) var queue: [Track] = []
    /// Where we are in `queue` (the last track of the list that played).
    private var anchor: String?
    /// Tracks you added by hand (« Lire ensuite » / « Ajouter à la file »): played before the list goes on.
    private(set) var upNext: [Track] = []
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
        NowPlaying.setUp(self)
    }

    var progress: Double { duration > 0 ? min(time / duration, 1) : 0 }

    func play(_ track: Track, in list: [Track]) {
        queue = list.filter(\.playable)
        anchor = track.id
        start(track)
    }

    // MARK: – Up next

    /// What comes after the current track: your added tracks, then the rest of the list.
    var listAfter: [Track] {
        guard let anchor, let i = queue.firstIndex(where: { $0.id == anchor }) else { return [] }
        return Array(queue[(i + 1)...])
    }

    func playNext(_ track: Track) {
        guard track.playable else { return }
        upNext.removeAll { $0.id == track.id }
        upNext.insert(track, at: 0)
        if current == nil { next() }
    }

    func addToQueue(_ track: Track) {
        guard track.playable else { return }
        upNext.removeAll { $0.id == track.id }
        upNext.append(track)
        if current == nil { next() }
    }

    func removeFromUpNext(at offsets: IndexSet) { upNext.remove(atOffsets: offsets) }
    func moveUpNext(from: IndexSet, to: Int) { upNext.move(fromOffsets: from, toOffset: to) }
    func clearUpNext() { upNext.removeAll() }

    /// Skips the list from here: removes a coming track of the list.
    func removeFromList(_ id: String) {
        guard id != anchor else { return }
        queue.removeAll { $0.id == id }
    }

    /// Jumps to a track in « À suivre ».
    func jump(toUpNext index: Int) {
        guard upNext.indices.contains(index) else { return }
        start(upNext.remove(at: index))
    }

    func jump(toList id: String) {
        guard let t = queue.first(where: { $0.id == id }) else { return }
        anchor = id
        start(t)
    }

    private func start(_ track: Track) {
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "Fichier introuvable : \(track.title)"
            return
        }
        errorMessage = nil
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
            time = Double(track.duration) * startFraction
            player.seek(to: CMTime(seconds: Double(track.duration) * startFraction, preferredTimescale: 600))
        }
        isPlaying = true
        NowPlaying.started(track, player: self)
        player.play()
    }

    private func trackEnded() {
        if autoAdvance, next() { return }
        isPlaying = false
        NowPlaying.update(self)
    }

    func togglePlay() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        guard current != nil, isPlaying else { return }
        player.pause()
        isPlaying = false
        NowPlaying.update(self)
    }

    func resume() {
        guard current != nil, !isPlaying else { return }
        NowPlaying.otherPlayersPause()
        player.play()
        isPlaying = true
        NowPlaying.update(self)
    }

    @discardableResult
    func next() -> Bool {
        if !upNext.isEmpty { start(upNext.removeFirst()); return true }
        guard let t = listAfter.first else { return false }
        anchor = t.id
        start(t)
        return true
    }

    func previous() {
        guard let current else { return }
        if time > 3 { seek(to: 0); return }
        // From an added track, go back to the list; otherwise one step back in the list.
        if current.id != anchor, let a = queue.first(where: { $0.id == anchor }) { start(a) }
        else if let i = queue.firstIndex(where: { $0.id == current.id }), i > 0 {
            anchor = queue[i - 1].id
            start(queue[i - 1])
        } else { seek(to: 0) }
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        let t = max(0, min(fraction, 0.999)) * duration
        time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        NowPlaying.update(self)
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

/// Makes TagSync a "now playing" app of the Mac, like Music or Spotify: Control Center,
/// the media keys, AirPods and apps such as boring.notch see and control it. And only one
/// player plays at a time: Music or Spotify starting pauses TagSync, TagSync starting pauses them.
@MainActor
private enum NowPlaying {
    private static var observers: [NSObjectProtocol] = []

    static func setUp(_ player: Player) {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.isEnabled = true
            command.addTarget { [weak player] _ in
                Task { @MainActor in if let player { action(player) } }
                return .success
            }
        }
        on(c.playCommand) { $0.resume() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.togglePlay() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = e.positionTime
            Task { @MainActor in
                if let player, player.duration > 0 { player.seek(to: seconds / player.duration) }
            }
            return .success
        }

        // Music and Spotify announce every play / pause to the whole Mac.
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main) { [weak player] note in
                guard note.userInfo?["Player State"] as? String == "Playing" else { return }
                MainActor.assumeIsolated { player?.pause() }
            })
        }
    }

    static func started(_ track: Track, player: Player) {
        otherPlayersPause()
        update(player)
        Task { @MainActor in
            await Covers.shared.lookup(track)   // no cover in the file? look online
            var image = await Artwork.image(for: track)
            if image == nil { image = Covers.shared.cached(track) }
            guard let image, player.current?.id == track.id,
                  var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    static func update(_ player: Player) {
        let center = MPNowPlayingInfoCenter.default()
        guard let t = player.current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info = center.nowPlayingInfo ?? [:]
        if info[MPMediaItemPropertyPersistentID] as? String != t.id {
            info = [MPMediaItemPropertyPersistentID: t.id]   // new track: drop the old cover
        }
        info[MPMediaItemPropertyTitle] = t.title
        info[MPMediaItemPropertyArtist] = t.artist
        info[MPMediaItemPropertyAlbumTitle] = t.album
        info[MPMediaItemPropertyPlaybackDuration] = player.duration > 0 ? player.duration : Double(t.duration)
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.time
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        center.nowPlayingInfo = info
        center.playbackState = player.isPlaying ? .playing : .paused
    }

    /// Pauses Music and Spotify if they are open and playing (never launches them).
    static func otherPlayersPause() {
        let apps = [("com.apple.Music", "Music"), ("com.spotify.client", "Spotify")]
        let running = apps.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.0).isEmpty }
        guard !running.isEmpty else { return }
        let ids = running.map(\.0)
        Task.detached(priority: .userInitiated) {
            for id in ids {
                let src = "tell application id \"\(id)\" to if player state is playing then pause"
                var error: NSDictionary?
                NSAppleScript(source: src)?.executeAndReturnError(&error)
            }
        }
    }
}
