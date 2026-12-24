import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit
import WidgetKit

/// One run through a batch of tracks.
struct ChallengeSession: Identifiable {
    let id = UUID()
    let ids: [String]
    var index = 0
    var done: [String] = []
    var skipped = 0
    let started = Date()
    /// The day's count when the session started (to tell when the goal is reached).
    let doneTodayAtStart: Int
    /// Tracks of the day's goal already tagged before it (outside the Défi too): the count
    /// starts after them, 4 / 28 when 3 are done. 0 for a bonus session.
    var base = 0

    var position: Int { min(base + index + 1, total) }
    var total: Int { base + ids.count }
}

/// « Défi » on the iPhone: tag the library a few tracks a day, towards a date you choose.
/// The tags go through TagStore and the Wi-Fi sync as usual; only the goal and the days live
/// here (`ChallengeShared`, in the App Group so the widget can show them).
@MainActor
final class ChallengeStore: ObservableObject {
    static let shared = ChallengeStore()

    @Published private(set) var data: ChallengeData

    /// The session under way and the last one's summary, while the app runs (switching tabs
    /// mustn't lose them).
    @Published var session: ChallengeSession? {
        didSet { if (oldValue == nil) != (session == nil) { refreshMiniPlayers() } }
    }
    @Published var summary: ChallengeSession?
    /// The Défi screen is up (from the flame in Tracks, or the widget).
    @Published var isPresented = false
    /// Paused for other music: the session waits, the Défi offers to resume it or start anew.
    @Published private(set) var isPaused = false { didSet { refreshMiniPlayers() } }
    private var mainPlaying: AnyCancellable?

    /// The Défi runs (not paused for other music): the mini player shows it. Its screen being
    /// up doesn't count: while it opens or closes, the mini player stays on the Défi instead of
    /// flashing the app's track.
    var runsInBackground: Bool { session != nil && !isPaused }

    /// The lists show their mini player when the app's player is active (they watch it), or
    /// when the Défi runs in the background: a nudge through that player redraws them.
    private func refreshMiniPlayers() {
        DispatchQueue.main.async { PlayerController.shared.objectWillChange.send() }
    }

    /// Counted from the library by `refresh()`, not in a view's body (about 4,000 tracks).
    @Published private(set) var candidateIDs: [String] = []
    @Published private(set) var taggedCount = 0
    @Published private(set) var totalCount = 0
    /// Untagged tracks by genre, most first (for the genre menu).
    @Published private(set) var genresLeft: [(genre: String, count: Int)] = []

    private init() {
        data = ChallengeShared.load() ?? .fresh()
        // The app's player starting takes the sound from the Défi (iOS plays one at a time).
        mainPlaying = PlayerController.shared.$isPlaying
            .removeDuplicates()
            .filter { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.otherMusicStarted() }
        // Tagged by hand anywhere in the app, in the Défi or not: it counts for the day.
        taggedByHand = TagStore.shared.editedByHand
            .receive(on: RunLoop.main)
            .sink { [weak self] id in self?.trackEdited(id) }
    }

    private var taggedByHand: AnyCancellable?

    private func trackEdited(_ id: String) {
        guard Self.isTagged(TagStore.shared.tags(for: id)) else { return }
        if recordTagged(id) { Haptics.success() }
    }

    /// Other music started: the Défi pauses, and offers to resume when you come back to it.
    private func otherMusicStarted() {
        guard session != nil, !isPaused else { return }
        pause()
    }

    /// Pauses the Défi for other music: the Lock Screen goes back to that music.
    func pause() {
        ChallengePlayer.shared.pause()
        ChallengePlayer.shared.releaseLockScreen()
        isPaused = true
    }

    /// Back to the Défi: its track goes on, the other music pauses.
    func resume() {
        isPaused = false
        guard let s = session, s.ids.indices.contains(s.index),
              let t = MusicLibrary.shared.tracksById[s.ids[s.index]] else { return }
        ChallengePlayer.shared.load(t, autoplay: true)
    }

    /// The ✕, confirmed: the Défi screen closes, then the session ends behind it (ending it
    /// first showed the start screen for a moment). What was tagged stays counted.
    func stopAndClose() {
        isPresented = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            self.finish()
            self.summary = nil
        }
    }

    /// Drops the paused session for a new one (from today's goal screen).
    func startOver() {
        finish()
        summary = nil
    }

    // MARK: Rule

    /// A track counts as tagged with an energy and at least two of Style, Éléments and Situation
    /// (the Mac's rule). Less than that: probably stopped half-way, so it comes back.
    static func isTagged(_ t: TrackTags) -> Bool { !t.energy.isEmpty && filledDetails(t) >= 2 }

    /// How many of Style, Éléments and Situation have at least one tag.
    static func filledDetails(_ t: TrackTags) -> Int {
        [t.style, t.components, t.situation].filter { !$0.isEmpty }.count
    }

    /// Something was tagged or rated, but not enough to count as tagged.
    static func isStarted(_ t: TrackTags) -> Bool { t.rating > 0 || !t.isEmpty }

    // MARK: Settings

    var goalDate: Date {
        get { data.goalDate }
        set { data.goalDate = newValue; save() }
    }

    var weekdays: Set<Int> {
        get { Set(data.weekdays) }
        set { data.weekdays = newValue.sorted(); save() }
    }

    var genres: Set<String> {
        get { Set(data.genres) }
        set { data.genres = newValue.sorted(); save(); refresh() }
    }

    var order: ChallengeData.Order {
        get { data.order }
        set { data.order = newValue; save(); refresh() }
    }

    // MARK: Today

    var doneToday: Int { data.done() }
    var quotaToday: Int { data.quota() }
    var streak: Int { data.streak() }

    // MARK: Counting

    /// Counts what's tagged and lists today's candidates. Called when the tab shows, after a
    /// session and when the tags change (a sync), never from a body.
    func refresh() {
        let library = MusicLibrary.shared
        let tagStore = TagStore.shared
        let skipped = Set(data.day().skipped)
        let genres = Set(data.genres)
        var tagged = 0
        var left: [(track: Track, started: Bool, added: Date)] = []
        var byGenre: [String: Int] = [:]

        for track in library.tracks {
            let tags = tagStore.tags(for: track.id)
            if Self.isTagged(tags) { tagged += 1; continue }
            let genre = tags.genreOverride.isEmpty ? track.genre : tags.genreOverride
            if !genre.isEmpty { byGenre[genre, default: 0] += 1 }
            guard let item = library.mediaItem(for: track), !skipped.contains(track.id) else { continue }
            if !genres.isEmpty, !genres.contains(genre) { continue }
            left.append((track, Self.isStarted(tags), item.dateAdded))
        }

        let sorted: [(track: Track, started: Bool, added: Date)]
        switch data.order {
        case .recent:
            sorted = left.sorted { $0.added > $1.added }
        case .random:
            // Same order all day, so leaving and coming back offers the same tracks.
            let seed = ChallengeData.key(.now)
            sorted = left.sorted { Self.hash($0.track.id + seed) < Self.hash($1.track.id + seed) }
        }
        // Tracks started and left half-way first (in the chosen order), then the untouched ones.
        let ids = sorted.filter(\.started).map(\.track.id) + sorted.filter { !$0.started }.map(\.track.id)

        let untagged = library.tracks.count - tagged
        if candidateIDs != ids { candidateIDs = ids }
        if taggedCount != tagged { taggedCount = tagged }
        if totalCount != library.tracks.count { totalCount = library.tracks.count }
        genresLeft = byGenre.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { (genre: $0.key, count: $0.value) }
        // The widget works out a new day's goal from this.
        if data.untagged != untagged, !library.tracks.isEmpty {
            data.untagged = untagged
            save()
        }
    }

    private static func hash(_ s: String) -> UInt64 {
        s.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 }   // FNV-1a: stable between launches
    }

    // MARK: Session

    func start(count: Int) {
        refresh()
        let ids = Array(candidateIDs.prefix(count))
        guard let first = ids.first.flatMap({ MusicLibrary.shared.tracksById[$0] }) else {
            summary = nil
            return
        }
        // The day's goal is fixed at its first session, so tagging doesn't move it.
        let k = ChallengeData.key(.now)
        if data.days[k]?.quota == nil {
            data.days[k, default: .init()].quota = data.quota()
            save()
        }
        summary = nil
        isPaused = false
        var s = ChallengeSession(ids: ids, doneTodayAtStart: doneToday)
        let quota = quotaToday
        if doneToday < quota { s.base = doneToday }
        session = s
        ChallengePlayer.shared.load(first, autoplay: true)
    }

    func finish() {
        guard let s = session else { return }
        let seconds = Int(Date().timeIntervalSince(s.started))
        if seconds > 0 {
            data.days[ChallengeData.key(.now), default: .init()].seconds += seconds
            save()
        }
        // The session's music stops with it; the app's own player is left as it was.
        ChallengePlayer.shared.stop()
        isPaused = false
        session = nil
        summary = s.done.isEmpty ? nil : s
        refresh()
    }

    // MARK: Moving through the session

    private var currentTrack: Track? {
        guard let s = session, s.ids.indices.contains(s.index) else { return nil }
        return MusicLibrary.shared.tracksById[s.ids[s.index]]
    }

    /// On to the next track (›, the mini player, the Lock Screen). Tagged (an energy and 2 of
    /// Style, Éléments, Situation): it counts. Not yet: passed, back tomorrow, before the
    /// untouched ones. After the last one, the session ends.
    func advance() {
        guard let s = session else { return }
        if let t = currentTrack, !s.done.contains(t.id) {
            if Self.isTagged(TagStore.shared.tags(for: t.id)) {
                if recordTagged(t.id) { Haptics.success() }
                session?.done.append(t.id)
            } else {
                recordSkipped(t.id)
                session?.skipped += 1
            }
        }
        if s.index + 1 >= s.ids.count {
            finish()
        } else {
            session?.index += 1
            playCurrent()
        }
    }

    /// Back to the previous track, to fix or finish it.
    func goBack() {
        guard let s = session, s.index > 0 else { return }
        session?.index -= 1
        playCurrent()
    }

    /// The player follows the session, even with its screen closed.
    private func playCurrent() {
        if let t = currentTrack { ChallengePlayer.shared.load(t, autoplay: true) }
    }

    /// Returns true when this track just met the day's goal.
    @discardableResult
    func recordTagged(_ id: String) -> Bool {
        let k = ChallengeData.key(.now)
        var d = data.days[k] ?? .init()
        guard !d.tagged.contains(id) else { return false }
        let quota = data.quota()
        d.tagged.append(id)
        data.days[k] = d
        save()
        return quota > 0 && d.tagged.count == quota
    }

    func recordSkipped(_ id: String) {
        let k = ChallengeData.key(.now)
        var d = data.days[k] ?? .init()
        guard !d.skipped.contains(id) else { return }
        d.skipped.append(id)
        data.days[k] = d
        save()
    }

    private func save() {
        ChallengeShared.save(data)
        WidgetCenter.shared.reloadTimelines(ofKind: ChallengeShared.kind)
    }
}

// MARK: – The Défi's own player

/// Plays the Défi's tracks from their files, apart from the app's player: starting a Défi
/// doesn't touch the list being played elsewhere. That player is only paused (iOS gives the
/// sound to one at a time), with its queue and position kept, and goes on from the mini player.
final class ChallengePlayer: ObservableObject {
    static let shared = ChallengePlayer()

    @Published private(set) var trackID: String?
    @Published private(set) var isPlaying = false
    /// The track has no file on the phone (iCloud only): nothing to play.
    @Published private(set) var unavailable = false
    /// Time and duration apart, so the session screen doesn't redraw four times a second.
    let progress = ChallengeProgress()

    private var player: AVPlayer?
    private var track: Track?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?

    /// Puts `track` in the player (if not already there), and plays it when `autoplay`.
    func load(_ track: Track, autoplay: Bool) {
        if trackID == track.id, player != nil {
            if autoplay { play() }
            return
        }
        // The Lock Screen stays the Défi's while the track changes: emptied in between, it showed
        // a blank artwork for a moment.
        teardownPlayer()
        trackID = track.id
        self.track = track
        lockScreenArtwork = nil
        let item = MusicLibrary.shared.mediaItem(for: track)
        guard let url = item?.assetURL else { unavailable = true; return }
        unavailable = false
        let playerItem = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: playerItem)
        player = p
        progress.duration = item?.playbackDuration ?? 0
        progress.time = 0
        loadWaveform(id: track.id, url: url)
        updateLockScreen()
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                 queue: .main) { [weak self] t in
            guard let self, !self.progress.isScrubbing, !self.progress.isSeeking else { return }
            self.progress.time = t.seconds
        }
        // Follows the real state: another app or the main player taking the sound pauses it.
        statusObservation = p.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.isPlaying = p.timeControlStatus != .paused
                self?.updateLockScreen()
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: playerItem, queue: .main) { [weak self] _ in
            self?.player?.seek(to: .zero)
            self?.progress.time = 0
        }
        if autoplay { play() }
    }

    func play() {
        guard let player else { return }
        let main = PlayerController.shared
        if main.isPlaying {
            main.togglePlayPause()
            // Said at once (the system confirms a moment later): no « Reprendre » flash.
            main.isPlaying = false
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        takeLockScreen()
    }

    func pause() { player?.pause() }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        let target = min(max(seconds, 0), max(progress.duration - 0.5, 0))
        progress.time = target
        // The player's ticks wait for the seek to land: until then they still give the old
        // time, and the cursor jumped back before coming to the new place.
        progress.isSeeking = true
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                self?.progress.isSeeking = false
                self?.updateLockScreen()
            }
        }
    }

    func skip(by seconds: Double) { seek(to: progress.time + seconds) }

    func stop() {
        releaseLockScreen()
        teardownPlayer()
    }

    /// Lets go of the current track, the Lock Screen left as it is.
    private func teardownPlayer() {
        track = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        statusObservation = nil
        player?.pause()
        player = nil
        trackID = nil
        isPlaying = false
        unavailable = false
        progress.time = 0
        progress.duration = 0
        progress.waveform = []
    }

    // MARK: Lock Screen

    /// While the Défi plays, the Lock Screen and Control Center show its track (with a flame on
    /// the artwork, to tell it from the app's player) and their buttons drive it.
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    /// The ±10 s buttons, switched off while the Défi has the Lock Screen (iOS shows them in
    /// place of ⏮ ⏭), and put back as they were afterwards.
    private var skipWasEnabled: (forward: Bool, backward: Bool)?
    private var lockScreenArtwork: MPMediaItemArtwork?

    private func takeLockScreen() {
        if commandTargets.isEmpty {
            let center = MPRemoteCommandCenter.shared()
            func on(_ command: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> Void) {
                command.isEnabled = true
                let token = command.addTarget { event in
                    DispatchQueue.main.async { action(event) }
                    return .success
                }
                commandTargets.append((command, token))
            }
            on(center.playCommand) { [weak self] _ in self?.play() }
            on(center.pauseCommand) { [weak self] _ in self?.pause() }
            on(center.togglePlayPauseCommand) { [weak self] _ in self?.toggle() }
            // ⏮ ⏭ move through the Défi, as its ‹ › buttons do.
            on(center.nextTrackCommand) { _ in Task { @MainActor in ChallengeStore.shared.advance() } }
            on(center.previousTrackCommand) { _ in Task { @MainActor in ChallengeStore.shared.goBack() } }
            skipWasEnabled = (center.skipForwardCommand.isEnabled, center.skipBackwardCommand.isEnabled)
            center.skipForwardCommand.isEnabled = false
            center.skipBackwardCommand.isEnabled = false
            on(center.changePlaybackPositionCommand) { [weak self] event in
                if let e = event as? MPChangePlaybackPositionCommandEvent { self?.seek(to: e.positionTime) }
            }
        }
        updateLockScreen()
    }

    /// Back to the app's player (Défi paused for it, or over).
    func releaseLockScreen() {
        for (command, token) in commandTargets { command.removeTarget(token) }
        commandTargets = []
        if let was = skipWasEnabled {
            let center = MPRemoteCommandCenter.shared()
            center.skipForwardCommand.isEnabled = was.forward
            center.skipBackwardCommand.isEnabled = was.backward
            skipWasEnabled = nil
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateLockScreen() {
        guard !commandTargets.isEmpty, let track else { return }
        if lockScreenArtwork == nil {
            let image = Self.withFlame(MusicLibrary.shared.artwork(for: track, size: CGSize(width: 600, height: 600)))
            lockScreenArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: "Défi",
            MPMediaItemPropertyPlaybackDuration: progress.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: progress.time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let lockScreenArtwork { info[MPMediaItemPropertyArtwork] = lockScreenArtwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The artwork with a flame in a dark round badge, bottom right.
    private static func withFlame(_ base: UIImage?) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { context in
            let rect = CGRect(origin: .zero, size: size)
            if let base {
                base.draw(in: rect)
            } else {
                UIColor.systemGray5.setFill()
                context.fill(rect)
            }
            let d: CGFloat = 150
            let badge = CGRect(x: size.width - d - 28, y: size.height - d - 28, width: d, height: d)
            UIColor.black.withAlphaComponent(0.6).setFill()
            UIBezierPath(ovalIn: badge).fill()
            let config = UIImage.SymbolConfiguration(pointSize: 78, weight: .semibold)
            if let flame = UIImage(systemName: "flame.fill", withConfiguration: config)?
                .withTintColor(.systemOrange, renderingMode: .alwaysOriginal) {
                let s = flame.size
                flame.draw(in: CGRect(x: badge.midX - s.width / 2, y: badge.midY - s.height / 2,
                                      width: s.width, height: s.height))
            }
        }
    }

    // MARK: Waveform

    /// Waveforms already worked out, by track (main thread only). A session goes back and forth.
    private var waveforms: [String: [WaveBar]] = [:]
    static let waveformBars = 80

    private func loadWaveform(id: String, url: URL) {
        if let cached = waveforms[id] { progress.waveform = cached; return }
        progress.waveform = []
        Task.detached(priority: .utility) { [weak self] in
            let bars = await Self.readWaveform(url: url, bars: Self.waveformBars)
            await MainActor.run {
                guard let self, !bars.isEmpty else { return }
                self.waveforms[id] = bars
                if self.trackID == id { self.progress.waveform = bars }
            }
        }
    }

    /// The track in `bars` slices: loudness (0…1) and how much of it is bass. Read at 8 kHz mono
    /// (the lowest rate the reader accepts; below it throws): plenty for a picture, and quick.
    private static func readWaveform(url: URL, bars: Int) async -> [WaveBar] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 8000,
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        // Each sample, and its bass part: a one-pole low-pass at about 150 Hz.
        var samples: [Float] = []
        var basses: [Float] = []
        var low: Float = 0
        let alpha: Float = 1 - exp(-2 * .pi * 150 / 8000)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Int16](repeating: 0, count: length / 2)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk)
            for value in chunk {
                let x = Float(value)
                low += alpha * (x - low)
                samples.append(x)
                basses.append(low)
            }
        }
        guard samples.count >= bars else { return [] }

        // Root mean square per slice, then scaled to the loudest one. The bass share colours the
        // bar: drops and grooves (bass) apart from breakdowns and intros (no kick, no bass line).
        let size = samples.count / bars
        func rms(_ a: ArraySlice<Float>) -> Float { (a.reduce(0) { $0 + $1 * $1 } / Float(a.count)).squareRoot() }
        let raw = (0..<bars).map { i -> (Float, Float) in
            let range = (i * size)..<((i + 1) * size)
            let all = rms(samples[range])
            return (all, all > 0 ? min(rms(basses[range]) / all, 1) : 0)
        }
        let top = raw.map(\.0).max() ?? 0
        guard top > 0 else { return [] }
        let topBass = max(raw.map(\.1).max() ?? 1, 0.01)
        return raw.map { WaveBar(level: max($0.0 / top, 0.04), bass: $0.1 / topBass) }
    }
}

final class ChallengeProgress: ObservableObject {
    @Published var time: Double = 0
    @Published var duration: Double = 0
    /// The track in slices; empty until worked out.
    @Published var waveform: [WaveBar] = []
    /// While the finger is on the bar: the player's ticks don't pull it back.
    var isScrubbing = false
    /// A seek on its way.
    var isSeeking = false
}

/// One slice of a waveform: its loudness (0…1) and its share of bass (0…1).
struct WaveBar: Equatable {
    let level: Float
    let bass: Float
}
