import Foundation

/// What the app and its widgets share. Compiled into both targets: the widget runs in its own
/// process and can't see the player, so the app leaves what's playing in the App Group.
enum WidgetShared {
    static let appGroup = "group.com.guillaume.tagsync"
    static let randomKind = "RandomPick"
    static let defaultBPM = 130
    /// Opening this from a widget shows the Now Playing screen.
    static let nowPlayingURL = URL(string: "tagsync://nowplaying")!

    /// Opening this plays a random track near `bpm`. The Lock Screen widgets use it: there a
    /// tap opens the app instead of running the die's intent, so the app plays on arrival.
    static func randomURL(bpm: Int) -> URL { URL(string: "tagsync://random?bpm=\(bpm)")! }

    /// The tempo asked by a `randomURL`, nil for any other link.
    static func randomBPM(in url: URL) -> Int? {
        guard url.scheme == "tagsync", url.host == "random" else { return nil }
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "bpm" }?.value
        return value.flatMap(Int.init) ?? defaultBPM
    }

    /// The track the player is on, as the widget shows it.
    struct NowPlaying: Codable, Equatable {
        var id: String
        var title: String
        var artist: String
        var bpm: Double
        var isPlaying: Bool
    }

    private static let nowPlayingKey = "widget.nowPlaying"
    private static let targetBPMKey = "widget.targetBPM"
    static let bpmRange = 60...200

    /// nil when the App Group isn't set up (signing without the capability): the widget
    /// then stays on its "Au hasard" button, which still works.
    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static var artworkURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("nowplaying-artwork.jpg")
    }

    /// The tempo the widgets pick around, set with their − / + buttons. One value for all of
    /// them: you look for a tempo, not a tempo per widget.
    static var targetBPM: Int {
        get {
            let stored = defaults?.integer(forKey: targetBPMKey) ?? 0
            return stored > 0 ? stored : defaultBPM
        }
        set { defaults?.set(min(max(newValue, bpmRange.lowerBound), bpmRange.upperBound), forKey: targetBPMKey) }
    }

    static func readNowPlaying() -> NowPlaying? {
        guard let data = defaults?.data(forKey: nowPlayingKey) else { return nil }
        return try? JSONDecoder().decode(NowPlaying.self, from: data)
    }

    static func writeNowPlaying(_ value: NowPlaying?) {
        guard let defaults else { return }
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: nowPlayingKey)
        } else {
            defaults.removeObject(forKey: nowPlayingKey)
        }
    }
}
