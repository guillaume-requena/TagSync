import Foundation
import MediaPlayer
import UIKit
import AVFoundation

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

    /// Every track, those in the trash included (`tracks` and the artist / genre lists leave
    /// them out; the id and title lookups keep them, for sync and playback).
    private var allTracks: [Track] = []

    // Raw MPMediaItems for playback
    private(set) var mediaItems: [String: MPMediaItem] = [:]

    /// Labels read from file metadata (TPUB / Publisher), keyed by track ID.
    /// Populated immediately from disk cache, then refreshed by background scan.
    @Published private(set) var trackLabels: [String: String] = [:]

    private let labelCacheURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("tagsync_labels_cache.json")
    }()

    // Artwork cache — avoids re-decoding the same image per row
    private let artworkCache = NSCache<NSString, UIImage>()

    // MARK: – Lookups

    func tracks(forArtist artist: String) -> [Track] { tracksByArtist[artist] ?? [] }
    func tracks(forGenre  genre:  String) -> [Track] { tracksByGenre[genre]   ?? [] }
    func mediaItem(for track: Track)      -> MPMediaItem? { mediaItems[track.id] }

    /// Effective label for a track: TagStore override if set, otherwise file metadata label.
    func effectiveLabel(for track: Track, tagStore: TagStore) -> String {
        let override = tagStore.tags(for: track.id).labelOverride
        return override.isEmpty ? (trackLabels[track.id] ?? "") : override
    }

    /// Tracks grouped by their effective label (override wins over file metadata).
    func tracksByEffectiveLabel(tagStore: TagStore) -> [String: [Track]] {
        var result: [String: [Track]] = [:]
        for track in tracks {
            let label = effectiveLabel(for: track, tagStore: tagStore)
            guard !label.isEmpty else { continue }
            result[label, default: []].append(track)
        }
        return result
    }

    func artwork(for track: Track, size: CGSize = CGSize(width: 120, height: 120)) -> UIImage? {
        let key = "\(track.id)-\(Int(size.width))" as NSString
        if let cached = artworkCache.object(forKey: key) { return cached }
        guard let item = mediaItems[track.id],
              let img  = item.artwork?.image(at: size) else { return nil }
        artworkCache.setObject(img, forKey: key)
        return img
    }

    // MARK: – File label reading

    /// Wipes the on-disk cache and triggers a fresh AVAsset scan.
    func rescanFileLabels() {
        try? FileManager.default.removeItem(at: labelCacheURL)
        trackLabels = [:]
        loadFileLabels(mediaMap: mediaItems, tracks: tracks)
    }

    private func loadFileLabels(mediaMap: [String: MPMediaItem], tracks: [Track]) {
        // Populate from disk cache immediately so labels appear without waiting
        if let data    = try? Data(contentsOf: labelCacheURL),
           let cached  = try? JSONDecoder().decode([String: String].self, from: data) {
            trackLabels = cached
        }

        let cacheURL = labelCacheURL
        Task.detached(priority: .utility) { [weak self] in
            var labels: [String: String] = [:]
            for track in tracks {
                guard let item = mediaMap[track.id],
                      let url = item.assetURL else { continue }
                let asset = AVURLAsset(url: url)
                guard let metadata = try? await asset.load(.metadata) else { continue }
                // Try common key first (works across MP3/MP4/AIFF)
                for metaItem in metadata {
                    if metaItem.commonKey == .commonKeyPublisher,
                       let val = try? await metaItem.load(.stringValue) {
                        let trimmed = val.trimmingCharacters(in: .whitespaces)
                        if !trimmed.isEmpty { labels[track.id] = trimmed; break }
                    }
                }
                // Fallback: ID3 TPUB frame
                if labels[track.id] == nil {
                    for metaItem in metadata where metaItem.keySpace == .id3 {
                        if let key = metaItem.key as? String, key == "TPUB",
                           let val = try? await metaItem.load(.stringValue) {
                            let trimmed = val.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty { labels[track.id] = trimmed; break }
                        }
                    }
                }
            }
            // Persist to disk for next launch
            if let data = try? JSONEncoder().encode(labels) {
                try? data.write(to: cacheURL, options: .atomic)
            }
            let result = labels
            await MainActor.run { [weak self] in
                self?.trackLabels = result
                print("[MusicLibrary] Scanned file labels for \(result.count) track(s)")
            }
        }
    }

    // MARK: – Auth & load

    /// Callers of `loaded()` waiting for the current load to finish.
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []

    /// The library, loading it first if needed. A widget or Shortcut can start the app in the
    /// background, before any screen has asked for the tracks.
    @MainActor
    func loaded() async -> Bool {
        if !tracks.isEmpty { return true }
        authStatus = MPMediaLibrary.authorizationStatus()
        guard authStatus == .authorized else { return false }
        await withCheckedContinuation { continuation in
            loadWaiters.append(continuation)
            if !isLoading { loadTracks() }
        }
        return !tracks.isEmpty
    }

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

    /// Leaves the tracks in the trash out of the lists. Called after loading and whenever the
    /// trash changes. `allTracks` is sorted by title, and filtering and grouping keep that order.
    func applyTrash() {
        let trash = PhoneTrash.shared
        let visible = allTracks.filter { !trash.hides($0) }
        let byArtist = Dictionary(grouping: visible, by: \.artist)
        let byGenre  = Dictionary(grouping: visible, by: \.genre)
        tracksByArtist = byArtist
        tracksByGenre  = byGenre
        artistNames = byArtist.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        genreNames  = byGenre.keys
            .filter { !$0.isEmpty && $0 != "Unknown" }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        tracks = visible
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
                self?.allTracks          = tracks
                self?.mediaItems         = mediaMap
                self?.tracksById         = byId
                self?.tracksByTitleArtist = byTitleArtistSingle
                self?.applyTrash()
                self?.warnings           = allWarnings
                self?.isLoading          = false
                // Back to the track that was playing before iOS ended the app (paused).
                PlayerController.shared.restoreSavedState()
                // iOS can give every track a new ID (system update, re-sync): follow them first
                TrackRefs.update(with: tracks)
                // None of the stored tags belong to a current track (new IDs we had no reference
                // for): get them back from Rekordbox without waiting for a manual sync.
                let stored = TagStore.shared.tagMap
                let tagsLost = !stored.isEmpty && !tracks.isEmpty
                    && tracks.allSatisfy { stored[$0.id] == nil }
                // Resolve any Rekordbox-imported "Title|||Artist" keys to persistent IDs
                TagStore.shared.resolveImportedKeys(using: tracks)
                // Import Rekordbox playlists if a fresh import file is present
                PlaylistStore.shared.resolveImportedPlaylists(using: tracks)
                // Read Publisher/Label from file metadata in the background
                self?.loadFileLabels(mediaMap: mediaMap, tracks: tracks)
                if tagsLost { Task { await BridgeClient.shared.recoverTags() } }
                let waiters = self?.loadWaiters ?? []
                self?.loadWaiters = []
                waiters.forEach { $0.resume() }
            }
        }
    }
}

// MARK: – Track references

/// Remembers the title + artist behind each track ID, so tags and playlists can follow
/// their tracks when iOS changes the IDs.
enum TrackRefs {
    private static let fileURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("tagsync_track_refs.json")

    static func key(_ title: String, _ artist: String) -> String {
        "\(title.lowercased())|||\(artist.lowercased())"
    }

    /// Old ID → new ID, only for IDs that are gone and whose title + artist is exactly one track.
    static func moves(refs: [String: String], current: [(id: String, key: String)],
                      used: Set<String>) -> [String: String] {
        let ids   = Set(current.map(\.id))
        let byKey = Dictionary(grouping: current, by: \.key)
        var out: [String: String] = [:]
        for old in used where !ids.contains(old) {
            if let key = refs[old], let hits = byKey[key], hits.count == 1 { out[old] = hits[0].id }
        }
        // Two old IDs for one track (former duplicates): can't tell whose tags win, leave both.
        let targets = Dictionary(grouping: out.values, by: { $0 })
        return out.filter { targets[$0.value]?.count == 1 }
    }

    static func update(with tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        var refs: [String: String] = [:]
        if FileManager.default.fileExists(atPath: fileURL.path) {
            // Unreadable: leave the file alone rather than forget the old IDs.
            guard let data = try? Data(contentsOf: fileURL),
                  let saved = try? JSONDecoder().decode([String: String].self, from: data) else { return }
            refs = saved
        }
        let tags = TagStore.shared, lists = PlaylistStore.shared
        let current = tracks.map { (id: $0.id, key: key($0.title, $0.artist)) }
        let inLists = lists.referencedIDs
        // Skip moves with nothing left to do, or every launch would make a new backup.
        let found = moves(refs: refs, current: current, used: Set(tags.tagMap.keys).union(inLists))
            .filter { inLists.contains($0.key) || tags.tagMap[$0.value] == nil }
        if !found.isEmpty {
            guard tags.backup(reason: "before-relink") != nil || tags.tagMap.isEmpty,
                  lists.backup(reason: "before-relink") else { return }
            let kept = tags.relink(found)
            lists.relink(found)
            for old in found.keys where !kept.contains(old) { refs[old] = nil }
            print("[TrackRefs] Re-linked \(found.count) track(s), \(kept.count) kept their existing tags")
        }
        for c in current { refs[c.id] = c.key }
        if let data = try? JSONEncoder().encode(refs) { try? data.write(to: fileURL, options: .atomic) }
    }
}

// MARK: – Trash

/// Tracks deleted on the phone. The phone deletes nothing itself: at the next sync they go to
/// the Mac's trash, and only the Mac deletes them for real. Until then they can be put back.
/// Tracks the Mac holds in its trash stay hidden here too.
final class PhoneTrash: ObservableObject {
    static let shared = PhoneTrash()

    struct Entry: Codable, Identifiable, Hashable {
        let id: String          // the track's persistent id on this phone
        let title: String
        let artist: String
    }

    /// Waiting for the next sync.
    @Published private(set) var pending: [Entry] = [] { didSet { save() } }
    /// Title + artist of what the Mac's trash held at the last sync.
    @Published private(set) var onMac: Set<String> = [] { didSet { save() } }

    private let defaults = UserDefaults.standard
    private enum Keys { static let pending = "trash.pending", onMac = "trash.onMac" }

    private init() {
        if let data = defaults.data(forKey: Keys.pending),
           let list = try? JSONDecoder().decode([Entry].self, from: data) { pending = list }
        onMac = Set(defaults.stringArray(forKey: Keys.onMac) ?? [])
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(pending), forKey: Keys.pending)
        defaults.set(Array(onMac), forKey: Keys.onMac)
    }

    /// Same folding as the Mac (case, accents, punctuation), so its names match the phone's.
    static func key(_ title: String, _ artist: String) -> String {
        let fold = { (s: String) in
            String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespaces.contains($0) }
                .map(Character.init))
        }
        return fold(title) + "\u{1F}" + fold(artist)
    }

    func hides(_ t: Track) -> Bool {
        pending.contains { $0.id == t.id } || onMac.contains(Self.key(t.title, t.artist))
    }

    func add(_ t: Track) {
        guard !pending.contains(where: { $0.id == t.id }) else { return }
        let player = PlayerController.shared
        if player.isActive && player.nowPlayingTrackID == t.id { player.skipToNext() }
        pending.append(Entry(id: t.id, title: t.title, artist: t.artist))
        MusicLibrary.shared.applyTrash()
    }

    func putBack(_ ids: Set<String>) {
        pending.removeAll { ids.contains($0.id) }
        MusicLibrary.shared.applyTrash()
    }

    /// After a sync: these were handed to the Mac, whose trash now holds `macTrash`.
    func synced(sent: [Entry], macTrash: [(title: String, artist: String)]) {
        let sentIds = Set(sent.map(\.id))
        pending.removeAll { sentIds.contains($0.id) }
        onMac = Set(macTrash.map { Self.key($0.title, $0.artist) })
        MusicLibrary.shared.applyTrash()
    }
}
