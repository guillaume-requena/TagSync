import Foundation
import MediaPlayer
import UIKit

// MARK: – Library warnings

struct LibraryWarning: Identifiable {
    enum Kind {
        case duplicatePersistentID(title: String, artist: String, id: String)
        case duplicateTitleArtist(title: String, artist: String, ids: [String])
        case cloudItem(title: String, artist: String)
    }
    let id    = UUID()
    let kind: Kind

    var headline: String {
        switch kind {
        case .duplicatePersistentID(let title, let artist, _):
            return "Duplicate ID: \(title) — \(artist)"
        case .duplicateTitleArtist(let title, let artist, _):
            return "Duplicate track: \(title) — \(artist)"
        case .cloudItem(let title, let artist):
            return "iCloud-only: \(title) — \(artist)"
        }
    }

    var detail: String {
        switch kind {
        case .duplicatePersistentID(_, _, let id):
            return "Two items share persistent ID \(id). Tagging may be unreliable."
        case .duplicateTitleArtist(_, _, let ids):
            return "Found \(ids.count) copies (IDs: \(ids.joined(separator: ", ")))."
        case .cloudItem:
            return "File is not downloaded locally — playback may fail without Wi-Fi."
        }
    }

    var iconName: String {
        switch kind {
        case .duplicatePersistentID, .duplicateTitleArtist: return "square.on.square"
        case .cloudItem:                                    return "icloud"
        }
    }
}

class MusicLibrary: ObservableObject {
    static let shared = MusicLibrary()

    @Published var tracks:      [Track]   = []
    @Published var authStatus:  MPMediaLibraryAuthorizationStatus = .notDetermined
    @Published var isLoading:   Bool      = false
    @Published var warnings:    [LibraryWarning] = []

    // MARK: – Cached indices (built once after load, O(1) lookups)
    private(set) var tracksByArtist:  [String: [Track]] = [:]
    private(set) var tracksByGenre:   [String: [Track]] = [:]
    private(set) var tracksById:      [String: Track]   = [:]   // id → Track
    private(set) var tracksByTitleArtist: [String: Track] = [:]  // "title|||artist" → Track
    private(set) var artistNames:     [String]          = []
    private(set) var genreNames:      [String]          = []

    // Raw MPMediaItems for playback
    private(set) var mediaItems: [String: MPMediaItem] = [:]

    // Artwork cache — avoids re-decoding the same image per row
    private let artworkCache = NSCache<NSString, UIImage>()

    // MARK: – Lookups

    func tracks(forArtist artist: String) -> [Track] { tracksByArtist[artist] ?? [] }
    func tracks(forGenre  genre:  String) -> [Track] { tracksByGenre[genre]   ?? [] }
    func mediaItem(for track: Track)      -> MPMediaItem? { mediaItems[track.id] }

    func artwork(for track: Track, size: CGSize = CGSize(width: 120, height: 120)) -> UIImage? {
        let key = "\(track.id)-\(Int(size.width))" as NSString
        if let cached = artworkCache.object(forKey: key) { return cached }
        guard let img = mediaItems[track.id]?.artwork?.image(at: size) else { return nil }
        artworkCache.setObject(img, forKey: key)
        return img
    }

    // MARK: – Auth & load

    func checkAndLoad() {
        authStatus = MPMediaLibrary.authorizationStatus()
        if authStatus == .authorized { loadTracks() }
    }

    func requestAccess() {
        MPMediaLibrary.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.authStatus = status
                if status == .authorized { self?.loadTracks() }
            }
        }
    }

    private func loadTracks() {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let query = MPMediaQuery.songs()
            let items = query.items ?? []

            var tracks:   [Track]              = []
            var mediaMap: [String: MPMediaItem] = [:]

            for item in items {
                guard let title = item.title, !title.isEmpty else { continue }
                let track = Track(
                    id: String(item.persistentID),
                    title: title,
                    artist: item.artist ?? "Unknown Artist",
                    album:  item.albumTitle ?? "",
                    genre:  item.genre ?? "Unknown",
                    bpm:    item.beatsPerMinute > 0 ? Double(item.beatsPerMinute) : 0,
                    libraryRating: item.rating,
                    persistentID:  item.persistentID
                )
                tracks.append(track)
                mediaMap[track.id] = item
            }
            tracks.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

            // Build index on background thread
            let byArtist = Dictionary(grouping: tracks, by: \.artist)
                .mapValues { $0.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
            let byGenre  = Dictionary(grouping: tracks, by: \.genre)
                .mapValues { $0.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
            let sortedArtists = byArtist.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            let sortedGenres  = byGenre.keys
                .filter { !$0.isEmpty && $0 != "Unknown" }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

            // Build ID index + detect duplicate persistent IDs
            var byId: [String: Track] = [:]
            var duplicateIDWarnings: [LibraryWarning] = []
            for t in tracks {
                if let existing = byId[t.id] {
                    print("[MusicLibrary] Duplicate persistent ID: '\(t.title)' by '\(t.artist)' shares ID \(t.id) with '\(existing.title)' by '\(existing.artist)'")
                    duplicateIDWarnings.append(LibraryWarning(kind: .duplicatePersistentID(title: t.title, artist: t.artist, id: t.id)))
                }
                byId[t.id] = t
            }

            // Build title+artist index + detect duplicate tracks
            var byTitleArtist: [String: [Track]] = [:]
            for t in tracks {
                let key = "\(t.title.lowercased())|||\(t.artist.lowercased())"
                byTitleArtist[key, default: []].append(t)
            }
            var duplicateTrackWarnings: [LibraryWarning] = []
            var byTitleArtistSingle: [String: Track] = [:]
            for (key, group) in byTitleArtist {
                byTitleArtistSingle[key] = group.first
                if group.count > 1 {
                    let t = group[0]
                    print("[MusicLibrary] Duplicate title+artist: '\(t.title)' by '\(t.artist)' has \(group.count) copies")
                    duplicateTrackWarnings.append(LibraryWarning(kind: .duplicateTitleArtist(
                        title: t.title, artist: t.artist, ids: group.map(\.id))))
                }
            }

            // Detect iCloud-only items with no local file (assetURL nil = can't play offline)
            var cloudWarnings: [LibraryWarning] = []
            for item in items {
                guard let title = item.title, !title.isEmpty else { continue }
                // assetURL is nil when the file is not available locally
                // (iCloud Music Library item not yet downloaded, or DRM-protected stream)
                if item.isCloudItem && item.assetURL == nil {
                    let artist = item.artist ?? "Unknown Artist"
                    cloudWarnings.append(LibraryWarning(kind: .cloudItem(title: title, artist: artist)))
                }
            }

            let allWarnings = duplicateIDWarnings + duplicateTrackWarnings + cloudWarnings

            DispatchQueue.main.async {
                self?.tracks             = tracks
                self?.mediaItems         = mediaMap
                self?.tracksByArtist     = byArtist
                self?.tracksByGenre      = byGenre
                self?.tracksById         = byId
                self?.tracksByTitleArtist = byTitleArtistSingle
                self?.artistNames        = sortedArtists
                self?.genreNames         = sortedGenres
                self?.warnings           = allWarnings
                self?.isLoading          = false
                // Resolve any Rekordbox-imported "Title|||Artist" keys to persistent IDs
                TagStore.shared.resolveImportedKeys(using: tracks)
                // Import Rekordbox playlists if a fresh import file is present
                PlaylistStore.shared.resolveImportedPlaylists(using: tracks)
            }
        }
    }
}
