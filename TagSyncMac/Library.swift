import Foundation
import Observation

enum Source: Hashable {
    case library            // « Morceaux »: every track
    case recent             // « Ajouts récents »
    case unplaced           // « Hors playlists »: in no playlist (so not on the USB key)
    case challenge          // « Défi »: tag a few tracks a day
    case trash              // « Corbeille »: set aside, deleted for real only when emptied
    case browse(BrowseKind) // Artistes, Albums, Genres, Labels
    case playlist(String)   // Playlist.id
}

/// The « Bibliothèque » groupings, as in Apple Music (plus Labels).
enum BrowseKind: String, CaseIterable, Hashable {
    case artists, albums, genres, labels

    var title: String {
        switch self {
        case .artists: "Artistes"
        case .albums: "Albums"
        case .genres: "Genres"
        case .labels: "Labels"
        }
    }
    var icon: String {
        switch self {
        case .artists: "music.microphone"
        case .albums: "square.stack"
        case .genres: "guitars"
        case .labels: "opticaldisc"
        }
    }
    /// What a track is grouped under ("" = none).
    func value(of t: Track) -> String {
        switch self {
        case .artists: t.artist
        case .albums: t.album
        case .genres: t.genre
        case .labels: t.label
        }
    }
    var noneTitle: String {
        switch self {
        case .artists: "Artiste inconnu"
        case .albums: "Sans album"
        case .genres: "Sans genre"
        case .labels: "Sans label"
        }
    }
}

/// One entry of a browse list: an artist, album, genre or label and its tracks.
struct BrowseGroup: Identifiable {
    let id: String          // the value ("" = none)
    let tracks: [Track]
}

/// The Rekordbox library as served by the bridge, plus filters and edits.
/// Edits are applied here at once and queued on the bridge, which writes them to
/// Rekordbox as soon as Rekordbox is closed.
@MainActor
@Observable
final class Library {
    static let shared = Library()

    private(set) var tracks: [Track] = [] {
        didSet { searchHays = [:] }
    }
    /// Each track's text for the search, folded once (not again on every key typed).
    @ObservationIgnored private var searchHays: [String: String] = [:]

    private func searchHay(_ t: Track) -> String {
        if let h = searchHays[t.id] { return h }
        let h = Self.searchKey("\(t.title) \(t.artist) \(t.album) \(t.genre) \(t.label) \(t.tagsText)")
        searchHays[t.id] = h
        return h
    }
    private(set) var byId: [String: Track] = [:]
    /// Every local track as served, those in the trash included (`tracks` leaves them out).
    @ObservationIgnored private var allTracks: [Track] = []
    /// The trash, and what each entry stands for in the library (see `applyTrash`).
    private(set) var trash: [TrashEntry] = []
    private(set) var trashMatches: [String: TrashMatch] = [:]

    enum TrashMatch: Hashable {
        case found(Track)
        case missing            // no such track (already gone, or renamed)
        case several(Int)       // the phone's names fit more than one track: not guessed
    }
    private(set) var playlists: [Playlist] = []
    private(set) var myTags: [TagCategory: [String]] = [:]
    private(set) var tagsyncFolder = "TagSync"
    /// The labels the pickers offer (Settings › Labels; the iPhone gets the same list).
    private(set) var myLabels: [String] = []

    func saveLabels(_ list: [String]) async {
        do { myLabels = try await BridgeAPI.saveLabels(list) }
        catch { errorMessage = error.localizedDescription }
    }
    private(set) var status: BridgeStatus?
    private(set) var isLoading = false
    private(set) var loadedOnce = false
    var errorMessage: String?
    var showSettings = false

    // Navigation & filters
    var source: Source = .library
    var search = ""
    var requiredTags: Set<String> = []
    var minRating = 0
    var genre: String?
    /// Group picked in each browse list (Artistes, Albums…), kept when you come back to it.
    var browseSelection: [BrowseKind: String] = [:]
    var label: String?
    var bpmMin: Double?
    var bpmMax: Double?
    var compatibleKey: String?      // Camelot key the list must mix with

    private var lastApplyStamp: String?

    // MARK: Loading

    func refresh() async {
        // The bridge travels inside the app: set it up (once per launch) before talking to it.
        do { try await BridgeInstaller.prepare() } catch {
            errorMessage = error.localizedDescription
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let feed = try await BridgeAPI.tracks()
            // Streaming tracks in Rekordbox (e.g. "soundcloud:tracks:…") have no file here, and the
            // sampler loops Rekordbox installs itself (…/rekordbox/Sampler/…) aren't music: both hidden.
            let local = feed.tracks.filter { $0.path.hasPrefix("/") && !$0.path.contains("/rekordbox/Sampler/") }
            allTracks = local
            if let t = try? await BridgeAPI.trash() { trash = t }
            applyTrash()
            playlists = feed.playlists
            tagsyncFolder = feed.tagsyncFolder
            var tags: [TagCategory: [String]] = [:]
            for cat in TagCategory.allCases {
                var names = feed.myTags[cat.rawValue] ?? []
                for t in feed.tracks { for n in t.tags(cat) where !names.contains(n) { names.append(n) } }
                tags[cat] = names
            }
            myTags = tags
            let known = feed.sections ?? [:]
            TagSections.shared.info = Dictionary(uniqueKeysWithValues: TagCategory.allCases.compactMap { c in
                known[c.rawValue].map { (c, $0) } })
            TagSections.shared.categories = feed.rekordboxCategories ?? []
            TagSections.shared.renamed = feed.renamedTags ?? []
            myLabels = feed.labels ?? labels
            requiredTags.formIntersection(tags.values.joined())   // a renamed or deleted tag would hide everything
            loadedOnce = true
            errorMessage = nil
            USBKeys.shared.libraryChanged()
            if case .playlist(let id) = source, playlist(id) == nil { source = .library }
        } catch {
            errorMessage = error.localizedDescription
        }
        await refreshStatus()
    }

    func refreshStatus() async {
        do {
            let s = try await BridgeAPI.status()
            let stamp = s.lastApply?.appliedAt
            let changed = loadedOnce && stamp != lastApplyStamp && lastApplyStamp != nil
            status = s
            lastApplyStamp = stamp
            if (s.conflicts ?? 0) > 0 || !conflicts.isEmpty { await loadConflicts() }
            // Rekordbox was just written (reload real ids), or the bridge wasn't up at launch.
            if (changed || !loadedOnce) && !isLoading { await refresh() }
        } catch {
            status = nil
        }
    }

    // MARK: Lists

    func playlist(_ id: String) -> Playlist? {
        playlists.first { $0.id == id } ?? USBKeys.shared.playlist(id)
    }

    var currentPlaylist: Playlist? {
        if case .playlist(let id) = source { return playlist(id) }
        return nil
    }

    func isEditable(_ p: Playlist) -> Bool { p.folderPath == tagsyncFolder }

    var setPlaylists: [Playlist] { playlists.filter(isEditable) }

    var sourceTitle: String {
        switch source {
        case .library: "Morceaux"
        case .recent: "Ajouts récents"
        case .unplaced: "Hors playlists"
        case .challenge: "Défi"
        case .trash: "Corbeille"
        case .browse(let k): browseSelection[k].map { $0.isEmpty ? k.noneTitle : $0 } ?? k.title
        case .playlist: currentPlaylist?.name ?? "Bibliothèque"
        }
    }

    /// How many tracks « Ajouts récents » shows, newest first.
    static let recentCount = 300

    /// Tracks of the current source, before filters (playlist order kept).
    var sourceTracks: [Track] {
        switch source {
        case .playlist:
            return currentPlaylist.map { $0.trackIds.compactMap { byId[$0] } } ?? tracks
        case .library:
            return tracks
        case .recent:
            return Array(tracks.sorted { $0.addedAt > $1.addedAt }.prefix(Self.recentCount))
        case .unplaced:
            return unplacedTracks
        case .challenge, .trash:
            return []
        case .browse(let k):
            guard let v = browseSelection[k] else { return [] }
            return tracks.filter { k.value(of: $0) == v }
        }
    }

    /// Tracks in no playlist at all (Rekordbox playlists and sets), newest first.
    var unplacedTracks: [Track] {
        let placed = Set(playlists.flatMap(\.trackIds))
        return tracks.filter { !placed.contains($0.id) }.sorted { $0.addedAt > $1.addedAt }
    }

    /// Artists, albums, genres or labels, A → Z (the "none" group last).
    func groups(_ kind: BrowseKind) -> [BrowseGroup] {
        // Exactly the artist field, as on the decks: no splitting, no names taken from titles.
        let byValue = Dictionary(grouping: tracks, by: kind.value(of:))
        return byValue.map { BrowseGroup(id: $0.key, tracks: $0.value) }.sorted { a, b in
            if a.id.isEmpty != b.id.isEmpty { return !a.id.isEmpty }
            return a.id.localizedCaseInsensitiveCompare(b.id) == .orderedAscending
        }
    }

    var hasFilters: Bool {
        !search.isEmpty || !requiredTags.isEmpty || minRating > 0 || genre != nil || label != nil
            || bpmMin != nil || bpmMax != nil || compatibleKey != nil
    }

    func clearFilters() {
        search = ""; requiredTags = []; minRating = 0; genre = nil; label = nil
        bpmMin = nil; bpmMax = nil; compatibleKey = nil
    }

    var visibleTracks: [Track] {
        let words = Self.searchWords(search)
        let compatible = compatibleKey.map(Camelot.compatible(with:))
        return sourceTracks.filter { t in
            if t.rating < minRating { return false }
            if let genre, t.genre != genre { return false }
            if let label, t.label != label { return false }
            if let bpmMin, t.bpm < bpmMin { return false }
            if let bpmMax, t.bpm > bpmMax { return false }
            if let compatible, !compatible.contains(t.key.uppercased()) { return false }
            if !requiredTags.isEmpty, !requiredTags.isSubset(of: Set(t.allTags)) { return false }
            if !words.isEmpty {
                let hay = searchHay(t)
                if !words.allSatisfy(hay.contains) { return false }
            }
            return true
        }
    }

    /// Search ignores case, accents and punctuation: « stacey chandler : all of my love » finds
    /// « All Of My Love », « tzhuk » finds « t-Zhuk », « alizee » finds « Alizée ».
    nonisolated static func searchKey(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespaces.contains($0)
        }.map(Character.init))
    }

    /// The words typed, in the same form as `searchKey` (a lone « : » or « - » is dropped).
    nonisolated static func searchWords(_ s: String) -> [String] {
        s.split(separator: " ").map { searchKey(String($0)) }.filter { !$0.isEmpty }
    }

    var genres: [String] {
        Array(Set(tracks.map(\.genre).filter { !$0.isEmpty })).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var labels: [String] {
        Array(Set(tracks.map(\.label).filter { !$0.isEmpty })).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    // MARK: Track edits

    func setRating(_ rating: Int, for id: String) {
        guard var t = byId[id], t.rating != rating else { return }
        t.rating = rating
        update(t)
        push([BridgeAPI.Change(title: t.title, artist: t.artist, rating: rating)])
    }

    enum EditableField { case genre, label, album }

    /// Genre / label / album, written to Rekordbox like the tags (when it is closed).
    func set(_ field: EditableField, _ value: String, for id: String) {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard var t = byId[id], !v.isEmpty else { return }
        var change = BridgeAPI.Change(title: t.title, artist: t.artist)
        switch field {
        case .genre: guard t.genre != v else { return }; t.genre = v; change.genre = v
        case .label: guard t.label != v else { return }; t.label = v; change.label = v
        case .album: guard t.album != v else { return }; t.album = v; change.album = v
        }
        update(t)
        push([change])
    }

    func toggleTag(_ name: String, _ category: TagCategory, for id: String) {
        guard var t = byId[id] else { return }
        var tags = t.tags(category)
        var change = BridgeAPI.Change(title: t.title, artist: t.artist)
        let ref = BridgeAPI.TagRef(category: category.rawValue, name: name)
        if let i = tags.firstIndex(of: name) { tags.remove(at: i); change.removeTags = [ref] }
        else {
            if TagSections.shared.info[category]?.single == true {     // one tag per track here
                change.removeTags = tags.map { .init(category: category.rawValue, name: $0) }
                tags = []
            }
            tags.append(name)
            change.addTags = [ref]
        }
        t.setTags(tags, for: category)
        update(t)
        push([change])
    }

    func addTagValue(_ name: String, to category: TagCategory) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !(myTags[category] ?? []).contains(n) else { return }
        myTags[category, default: []].append(n)
    }

    /// A change made in Réglages › Tags. Returns the reason if the bridge refused it.
    func changeTags(_ op: BridgeAPI.TagOp) async -> String? {
        do { try await BridgeAPI.send(op) }
        catch BridgeError.http(_, let msg) { return msg }
        catch { return error.localizedDescription }
        await refresh()
        return nil
    }

    // MARK: Trash

    /// Finds each trash entry's track (by file, or for the phone's entries by title and artist,
    /// and only when exactly one track fits) and hides those tracks from every list.
    private func applyTrash() {
        let byPath = Dictionary(allTracks.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let nameKey = { (title: String, artist: String) in
            Self.searchKey(title) + "\u{1F}" + Self.searchKey(artist) }
        let byName = Dictionary(grouping: allTracks) { nameKey($0.title, $0.artist) }
        var matches: [String: TrashMatch] = [:]
        for e in trash {
            if let path = e.path {
                matches[e.id] = byPath[path].map(TrashMatch.found) ?? .missing
            } else {
                let fits = byName[nameKey(e.title, e.artist)] ?? []
                matches[e.id] = fits.count == 1 ? .found(fits[0]) : fits.isEmpty ? .missing : .several(fits.count)
            }
        }
        trashMatches = matches
        let hidden = Set(matches.values.compactMap { if case .found(let t) = $0 { t.id } else { nil } })
        tracks = allTracks.filter { !hidden.contains($0.id) }
        byId = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// « Supprimer »: the tracks go to the trash, hidden at once and still whole in Rekordbox and
    /// Music, so it can be undone. Only emptying the trash deletes them.
    func moveToTrash(_ ids: [String]) {
        let gone = ids.compactMap { byId[$0] }
        guard !gone.isEmpty else { return }
        let set = Set(gone.map(\.id))
        if let playing = Player.shared.current, set.contains(playing.id), !Player.shared.next() {
            Player.shared.pause()
        }
        tracks.removeAll { set.contains($0.id) }
        for id in set { byId[id] = nil }
        Task {
            do { trash = try await BridgeAPI.trash(add: gone.map { .init(title: $0.title, artist: $0.artist, path: $0.path) }) }
            catch { errorMessage = error.localizedDescription }
            applyTrash()            // on failure, this brings them back
        }
    }

    /// Takes entries out of the trash: their tracks come back in the lists.
    func restore(_ entryIds: Set<String>) {
        guard !entryIds.isEmpty else { return }
        trash.removeAll { entryIds.contains($0.id) }
        applyTrash()
        Task {
            do { trash = try await BridgeAPI.trash(remove: Array(entryIds)) }
            catch { errorMessage = error.localizedDescription }
            applyTrash()
        }
    }

    /// Deletes the entries' tracks for real: from Rekordbox (with a backup, when it is closed,
    /// playlists included) and from Music.app, the file going to the Mac's Trash. Entries whose
    /// track is already gone have nothing left to delete: they just leave the trash. Those whose
    /// names fit several tracks stay, since guessing could delete the wrong one.
    func deleteForever(_ entryIds: Set<String>) {
        let picked = trash.filter { entryIds.contains($0.id) }
        let doomed = picked.compactMap { e -> (String, Track)? in
            if case .found(let t) = trashMatches[e.id] { (e.id, t) } else { nil }
        }
        let gone = picked.filter { trashMatches[$0.id] == .missing }.map(\.id)
        guard !doomed.isEmpty || !gone.isEmpty else { return }
        let ids = Set(doomed.map(\.1.id))
        allTracks.removeAll { ids.contains($0.id) }
        for i in playlists.indices where playlists[i].trackIds.contains(where: ids.contains) {
            playlists[i].trackIds.removeAll(where: ids.contains)
        }
        let leaving = Set(doomed.map(\.0) + gone)
        trash.removeAll { leaving.contains($0.id) }
        applyTrash()
        Task {
            do {
                if !doomed.isEmpty {
                    try await BridgeAPI.send(changes: doomed.map { _, t in
                        var c = BridgeAPI.Change(title: t.title, artist: t.artist)
                        c.delete = .init(path: t.path)
                        return c
                    })
                }
                trash = try await BridgeAPI.trash(remove: Array(leaving))
                await refreshStatus()
            } catch { errorMessage = error.localizedDescription }
            applyTrash()
        }
    }

    private func update(_ t: Track) {
        byId[t.id] = t
        if let i = tracks.firstIndex(where: { $0.id == t.id }) { tracks[i] = t }
    }

    private func push(_ changes: [BridgeAPI.Change]) {
        Task {
            do { try await BridgeAPI.send(changes: changes); await refreshStatus() }
            catch { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Playlist edits (only inside the Rekordbox "TagSync" folder)

    func uniqueName(_ base: String) -> String {
        let names = Set(setPlaylists.map { $0.name.lowercased() })
        if !names.contains(base.lowercased()) { return base }
        var n = 2
        while names.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    @discardableResult
    func createPlaylist(named name: String, with ids: [String] = []) -> Playlist {
        let p = Playlist(name: uniqueName(name), folderPath: tagsyncFolder, trackIds: ids, pending: true)
        playlists.append(p)
        save(p)
        return p
    }

    func duplicate(_ p: Playlist) -> Playlist {
        createPlaylist(named: p.name, with: p.trackIds)
    }

    func add(_ ids: [String], to playlistId: String, at index: Int? = nil) {
        edit(playlistId) { list in
            let new = ids.filter { !list.contains($0) }
            list.insert(contentsOf: new, at: min(index ?? list.count, list.count))
        }
    }

    /// Move `ids` (already in the playlist) so they sit before `beforeId` (or at the end).
    func move(_ ids: [String], before beforeId: String?, in playlistId: String) {
        edit(playlistId) { list in
            let moving = list.filter(ids.contains)
            let incoming = ids.filter { !list.contains($0) }
            list.removeAll(where: ids.contains)
            let at = beforeId.flatMap { list.firstIndex(of: $0) } ?? list.count
            list.insert(contentsOf: moving + incoming, at: at)
        }
    }

    func remove(_ ids: Set<String>, from playlistId: String) {
        edit(playlistId) { $0.removeAll(where: ids.contains) }
    }

    func setOrder(_ ids: [String], in playlistId: String) {
        edit(playlistId) { $0 = ids }
    }

    /// Renames a set: Rekordbox gets the old one removed and the new name written with the same tracks.
    func rename(_ p: Playlist, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard isEditable(p), !name.isEmpty, name != p.name,
              let i = playlists.firstIndex(where: { $0.id == p.id }) else { return }
        let unique = name.lowercased() == p.name.lowercased() ? name : uniqueName(name)
        let renamed = Playlist(name: unique, folderPath: p.folderPath, trackIds: p.trackIds, pending: true)
        playlists[i] = renamed
        if source == .playlist(p.id) { source = .playlist(renamed.id) }
        Task {
            do {
                try await BridgeAPI.send(playlists: [.init(name: p.name, delete: true),
                                                     .init(name: unique, trackIds: p.trackIds)])
                await refreshStatus()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func delete(_ p: Playlist) {
        guard isEditable(p) else { return }
        playlists.removeAll { $0.id == p.id }
        if source == .playlist(p.id) { source = .library }
        Task {
            do { try await BridgeAPI.send(playlists: [.init(name: p.name, delete: true)]); await refreshStatus() }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func edit(_ playlistId: String, _ body: (inout [String]) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistId }), isEditable(playlists[i]) else { return }
        body(&playlists[i].trackIds)
        playlists[i].pending = true
        save(playlists[i])
    }

    private func save(_ p: Playlist) {
        Task {
            do { try await BridgeAPI.send(playlists: [.init(name: p.name, trackIds: p.trackIds)]); await refreshStatus() }
            catch { errorMessage = error.localizedDescription }
        }
    }

    /// Conflicts with the phone (refreshed with the status).
    private(set) var conflicts: [Conflict] = []

    func loadConflicts() async {
        conflicts = (try? await BridgeAPI.conflicts()) ?? []
    }

    func resolve(_ c: Conflict, keep: String) async {
        do { try await BridgeAPI.resolve(c, keep: keep) } catch { errorMessage = error.localizedDescription }
        await loadConflicts()
        await refresh()
        await refreshStatus()
    }

    func writeNow() async {
        do { try await BridgeAPI.apply() } catch { errorMessage = error.localizedDescription }
        await refresh()
    }
}

// MARK: – Harmonic mixing

enum Camelot {
    /// Keys that mix with `key` ("8A"): same key, ±1 on the wheel, and the relative major/minor.
    static func compatible(with key: String) -> Set<String> {
        let k = key.uppercased()
        guard let letter = k.last, letter == "A" || letter == "B", let n = Int(k.dropLast()), (1...12).contains(n)
        else { return [k] }
        let other: Character = letter == "A" ? "B" : "A"
        let up = n % 12 + 1, down = (n + 10) % 12 + 1
        return ["\(n)\(letter)", "\(up)\(letter)", "\(down)\(letter)", "\(n)\(other)"]
    }

    /// Same rules and colours as the iPhone app: green = same key, yellow = ±1 on the
    /// wheel or relative major/minor.
    enum Match { case perfect, compatible, none }

    static func match(_ key: String, playing: String) -> Match {
        let k = key.uppercased(), p = playing.uppercased()
        guard !k.isEmpty, !p.isEmpty else { return .none }
        if k == p { return .perfect }
        return compatible(with: p).contains(k) ? .compatible : .none
    }
}

import SwiftUI

struct KeyBadge: View {
    let key: String
    let match: Camelot.Match
    var isPlaying = false

    var body: some View {
        if match == .none {
            Text(key).monospacedDigit()
                .foregroundStyle(isPlaying ? Theme.accent : .primary)
        } else {
            Text(key)
                .font(.caption.monospacedDigit().bold())
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(background, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(isPlaying ? .white : .black)
        }
    }

    private var background: Color {
        if isPlaying { return Theme.accent }
        return match == .perfect ? .green : Color(red: 1, green: 0.75, blue: 0)
    }
}
