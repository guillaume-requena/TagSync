import Foundation
import UIKit
import WidgetKit

extension Track {
    /// The BPM shown in the list: the file's, else the one imported from Rekordbox.
    var shownBPM: Double { bpm > 0 ? bpm : TagStore.shared.tags(for: id).bpm }
}

/// Random playback: a track near a tempo (widgets, Shortcuts) or the whole list shuffled.
/// On the main actor because the intents call it from there and it drives the player.
@MainActor
enum RandomPlay {
    /// Tracks around `target`, widening the window until there's a real choice
    /// (at least two, so a re-roll can land on another track).
    static func candidates(near target: Double, in tracks: [Track]) -> [Track] {
        let withBPM = tracks.compactMap { t -> (Track, Double)? in
            let b = t.shownBPM
            return b > 0 ? (t, b) : nil
        }
        for tolerance in [2.0, 4, 6, 10] {
            let found = withBPM.filter { abs($0.1 - target) <= tolerance }.map(\.0)
            if found.count >= 2 { return found }
        }
        return withBPM.filter { abs($0.1 - target) <= 10 }.map(\.0)
    }

    /// Plays one track at random near `target`, never the one already playing, followed by
    /// the rest of the window shuffled, so the music carries on at that tempo.
    static func playRandom(near target: Double) async {
        guard await MusicLibrary.shared.loaded() else { return }
        let library = MusicLibrary.shared
        let player = PlayerController.shared
        let playable = library.tracks.filter { library.mediaItem(for: $0) != nil }
        let pool = candidates(near: target, in: playable)
        let others = pool.filter { $0.id != player.nowPlayingTrackID }
        guard let pick = (others.isEmpty ? pool : others).randomElement() else { return }
        let queue = [pick] + pool.filter { $0.id != pick.id }.shuffled()
        player.play(track: pick, in: queue)
    }

    /// Plays `tracks` in a random order.
    static func shuffle(_ tracks: [Track]) {
        let library = MusicLibrary.shared
        let queue = tracks.filter { library.mediaItem(for: $0) != nil }.shuffled()
        guard let first = queue.first else { return }
        PlayerController.shared.play(track: first, in: queue)
    }

    /// Play / pause from a widget. If iOS had ended the app, loading the library first puts
    /// the last track back in the player.
    static func togglePlayback() async {
        guard await MusicLibrary.shared.loaded() else { return }
        PlayerController.shared.togglePlayPause()
    }
}

/// Leaves what's playing in the App Group and asks the widgets to redraw, only when the
/// track or the play state actually changed. Called on the main thread by PlayerController.
enum NowPlayingShare {
    private static var last: WidgetShared.NowPlaying?

    static func publish() {
        let player = PlayerController.shared
        let id = player.nowPlayingTrackID
        guard player.isActive, !id.isEmpty else { return }
        let track = MusicLibrary.shared.tracksById[id]
        let bpm = track?.shownBPM ?? TagStore.shared.tags(for: id).bpm
        let now = WidgetShared.NowPlaying(id: id, title: player.nowPlayingTitle,
                                          artist: player.nowPlayingArtist, bpm: bpm,
                                          isPlaying: player.isPlaying)
        guard now != last else { return }
        if now.id != last?.id { writeArtwork(for: track) }
        last = now
        WidgetShared.writeNowPlaying(now)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.randomKind)
    }

    /// A small JPEG: widgets have little memory and only show it at about 150 points.
    private static func writeArtwork(for track: Track?) {
        guard let url = WidgetShared.artworkURL else { return }
        let image = track.flatMap { MusicLibrary.shared.artwork(for: $0, size: CGSize(width: 300, height: 300)) }
        if let data = image?.jpegData(compressionQuality: 0.8) {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
