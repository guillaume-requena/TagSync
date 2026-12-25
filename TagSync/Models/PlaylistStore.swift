import Foundation

// MARK: – Data model

struct Playlist: Codable, Identifiable {
    var id:                String   = UUID().uuidString
    var name:              String
    var folderPath:        String   = ""   // e.g. "Selecta/VDXXL" (empty = root)
    var trackIDs:          [String] = []
    var rekordboxTrackIDs: [String] = []   // original snapshot from Rekordbox
    var isFromRekordbox:   Bool     = false
    var createdAt:         Date     = Date()

    init(name: String, folderPath: String = "") {
        self.name = name
        self.folderPath = folderPath
    }

    // Tolerant decoder so old JSON without new fields doesn't break
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id                = (try? c.decodeIfPresent(String.self,   forKey: .id))                ?? UUID().uuidString
        name              = (try? c.decodeIfPresent(String.self,   forKey: .name))              ?? ""
        folderPath        = (try? c.decodeIfPresent(String.self,   forKey: .folderPath))        ?? ""
        trackIDs          = (try? c.decodeIfPresent([String].self, forKey: .trackIDs))          ?? []
        rekordboxTrackIDs = (try? c.decodeIfPresent([String].self, forKey: .rekordboxTrackIDs)) ?? []
        isFromRekordbox   = (try? c.decodeIfPresent(Bool.self,     forKey: .isFromRekordbox))   ?? false
        createdAt         = (try? c.decodeIfPresent(Date.self,     forKey: .createdAt))         ?? Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, folderPath, trackIDs, rekordboxTrackIDs, isFromRekordbox, createdAt
    }

    /// Full Rekordbox-compatible path, e.g. "ROOT/Selecta/VDXXL/Dark Groove".
    /// Use this when exporting back to Rekordbox XML.
    var rekordboxPath: String {
        folderPath.isEmpty ? "ROOT/\(name)" : "ROOT/\(folderPath)/\(name)"
    }
}

// MARK: – Tree node

indirect enum PlaylistTreeNode: Identifiable {
    case folder(id: String, name: String, children: [PlaylistTreeNode])
    case playlist(Playlist)

    var id: String {
        switch self {
        case .folder(let fid, _, _): return "folder:\(fid)"
        case .playlist(let p):       return p.id
        }
    }
}

// MARK: – Store

class PlaylistStore: ObservableObject {
    static let shared = PlaylistStore()

    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var deletedRekordboxPlaylists: [Playlist] = []

    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("tagsync_playlists.json")
    }()

    private let deletedFileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("tagsync_deleted_playlists.json")
    }()

    init() { load(); loadDeleted() }

    // MARK: – Tree

    var treeNodes: [PlaylistTreeNode] { buildTree(from: playlists) }

    /// All unique intermediate folder paths (from playlists + user-created empty folders).
    var allFolderPaths: [String] {
        var folders = Set<String>()
        for p in playlists where !p.folderPath.isEmpty {
            var path = p.folderPath
            while !path.isEmpty {
                folders.insert(path)
                if let idx = path.lastIndex(of: "/") {
                    path = String(path[..<idx])
                } else { break }
            }
        }
        folders.formUnion(explicitFolders)
        return folders.sorted()
    }

    // MARK: – Explicit (empty) folders

    private static let explicitFoldersKey = "tagsync_explicitFolders_v1"

    private var explicitFolders: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.explicitFoldersKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.explicitFoldersKey) }
    }

    func createFolder(path: String) {
        guard !path.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var folders = explicitFolders
        folders.insert(path)
        explicitFolders = folders
        objectWillChange.send()
    }

    /// Deletes a folder and every playlist nested inside it (at any depth).
    func removeFolder(path: String) {
        let affected = playlists.filter {
            $0.isFromRekordbox && ($0.folderPath == path || $0.folderPath.hasPrefix(path + "/"))
        }
        for p in affected where !deletedRekordboxPlaylists.contains(where: { $0.id == p.id }) {
            addToDeletedBlocklist(name: p.name, folderPath: p.folderPath)
            deletedRekordboxPlaylists.insert(p, at: 0)
        }
        if !affected.isEmpty { saveDeleted() }

        playlists.removeAll { $0.folderPath == path || $0.folderPath.hasPrefix(path + "/") }
        var folders = explicitFolders
        folders = folders.filter { $0 != path && !$0.hasPrefix(path + "/") }
        explicitFolders = folders
        save()
        objectWillChange.send()
    }

    private func buildTree(from list: [Playlist]) -> [PlaylistTreeNode] {
        buildTreeNodes(from: list, folderPaths: Set(allFolderPaths))
    }

    var deletedTreeNodes: [PlaylistTreeNode] {
        var folderSet = Set<String>()
        for p in deletedRekordboxPlaylists where !p.folderPath.isEmpty {
            var path = p.folderPath
            while !path.isEmpty {
                folderSet.insert(path)
                if let idx = path.lastIndex(of: "/") { path = String(path[..<idx]) } else { break }
            }
        }
        return buildTreeNodes(from: deletedRekordboxPlaylists, folderPaths: folderSet)
    }

    private func buildTreeNodes(from list: [Playlist], folderPaths: Set<String>) -> [PlaylistTreeNode] {
        var byFolder: [String: [Playlist]] = [:]
        for p in list { byFolder[p.folderPath, default: []].append(p) }

        func childFolders(of parent: String) -> [String] {
            folderPaths.filter { folder in
                if let idx = folder.lastIndex(of: "/") {
                    return String(folder[..<idx]) == parent
                } else {
                    return parent.isEmpty
                }
            }.sorted()
        }

        func buildFolder(path: String, name: String) -> PlaylistTreeNode {
            var children: [PlaylistTreeNode] = []
            for sub in childFolders(of: path) {
                let subName = sub.components(separatedBy: "/").last ?? sub
                children.append(buildFolder(path: sub, name: subName))
            }
            let leaves = (byFolder[path] ?? []).sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            children.append(contentsOf: leaves.map { .playlist($0) })
            return .folder(id: path, name: name, children: children)
        }

        var result: [PlaylistTreeNode] = []
        for folder in childFolders(of: "") {
            result.append(buildFolder(path: folder, name: folder))
        }
        let root = (byFolder[""] ?? []).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        result.append(contentsOf: root.map { .playlist($0) })
        return result
    }

    // MARK: – Read

    func tracks(in playlist: Playlist) -> [Track] {
        let lib = MusicLibrary.shared
        var seen = Set<String>()
        return playlist.trackIDs.compactMap { id in
            guard seen.insert(id).inserted else { return nil } // skip duplicates
            return lib.tracksById[id]                          // skip stale IDs
        }
    }

    // MARK: – Write

    @discardableResult
    func createPlaylist(name: String, folderPath: String = "") -> String {
        let p = Playlist(name: name, folderPath: folderPath)
        playlists.append(p)
        save()
        return p.id
    }

    func addTrack(_ trackID: String, to playlistID: String) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        guard !playlists[i].trackIDs.contains(trackID) else { return }
        playlists[i].trackIDs.append(trackID)
        save()
    }

    func removeTrack(_ trackID: String, from playlistID: String) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[i].trackIDs.removeAll { $0 == trackID }
        save()
    }

    func renamePlaylist(id: String, to newName: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = newName
        save()
    }

    func removePlaylist(id: String) {
        if let p = playlists.first(where: { $0.id == id }), p.isFromRekordbox {
            addToDeletedBlocklist(name: p.name, folderPath: p.folderPath)
            if !deletedRekordboxPlaylists.contains(where: { $0.id == p.id }) {
                deletedRekordboxPlaylists.insert(p, at: 0)
                saveDeleted()
            }
        }
        playlists.removeAll { $0.id == id }
        save()
    }

    func restoreDeletedPlaylist(id: String) {
        guard let i = deletedRekordboxPlaylists.firstIndex(where: { $0.id == id }) else { return }
        let p = deletedRekordboxPlaylists[i]
        // Remove from blocklist so next import doesn't skip it
        var bl = deletedBlocklist
        bl.remove("\(p.name)||||\(p.folderPath)")
        UserDefaults.standard.set(Array(bl), forKey: Self.deletedBlocklistKey)
        // Restore folder path ancestry in explicit folders
        if !p.folderPath.isEmpty {
            var folders = explicitFolders
            var path = p.folderPath
            while !path.isEmpty {
                folders.insert(path)
                if let idx = path.lastIndex(of: "/") { path = String(path[..<idx]) } else { break }
            }
            explicitFolders = folders
        }
        // Put back into active playlists
        if !playlists.contains(where: { $0.id == id }) {
            playlists.append(p)
            save()
        }
        deletedRekordboxPlaylists.remove(at: i)
        saveDeleted()
    }

    func restoreDeletedFolder(path: String) {
        let ids = deletedRekordboxPlaylists
            .filter { $0.folderPath == path || $0.folderPath.hasPrefix(path + "/") }
            .map(\.id)
        for id in ids { restoreDeletedPlaylist(id: id) }
    }

    func removePlaylist(at offsets: IndexSet) {
        playlists.remove(atOffsets: offsets)
        save()
    }

    func contains(_ trackID: String, in playlistID: String) -> Bool {
        playlists.first(where: { $0.id == playlistID })?.trackIDs.contains(trackID) ?? false
    }

    // MARK: – Deleted-playlist blocklist

    private static let deletedBlocklistKey = "tagsync_deletedRekordboxPlaylists_v1"

    /// Keys of Rekordbox playlists the user has deliberately deleted on the phone.
    /// Format: "name||||folderPath"
    private var deletedBlocklist: Set<String> {
        let arr = UserDefaults.standard.stringArray(forKey: Self.deletedBlocklistKey) ?? []
        return Set(arr)
    }

    private func addToDeletedBlocklist(name: String, folderPath: String) {
        var current = deletedBlocklist
        current.insert("\(name)||||\(folderPath)")
        UserDefaults.standard.set(Array(current), forKey: Self.deletedBlocklistKey)
        print("[PlaylistStore] Blocklisted deleted Rekordbox playlist: '\(name)' in '\(folderPath)'")
    }

    private func isBlocklisted(name: String, folderPath: String) -> Bool {
        deletedBlocklist.contains("\(name)||||\(folderPath)")
    }

    // MARK: – Rekordbox import
    // Called by MusicLibrary after tracks have loaded.
    // Reads tagsync_playlists_import.json, matches Title+Artist → persistent IDs.

    func resolveImportedPlaylists(using tracks: [Track]) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let importURL = docs.appendingPathComponent("tagsync_playlists_import.json")
        guard FileManager.default.fileExists(atPath: importURL.path),
              let data = try? Data(contentsOf: importURL) else { return }

        struct ImportedTrack:    Decodable { let title: String; let artist: String }
        struct ImportedPlaylist: Decodable {
            let name:       String
            let folderPath: String?   // nil in old exports (pre-tree update)
            let tracks:     [ImportedTrack]
        }

        guard let imported = try? JSONDecoder().decode([ImportedPlaylist].self, from: data) else {
            print("[PlaylistStore] Failed to decode tagsync_playlists_import.json")
            return
        }

        var addedCount   = 0
        var updatedCount = 0
        var removedCount = 0

        // Build the set of (name, folderPath) keys present in this import file.
        // Any isFromRekordbox playlist NOT in this set gets removed — Rekordbox is the source of truth.
        let importedKeys = Set(imported.map { "\($0.name)||||\($0.folderPath ?? "")" })
        let toRemove = playlists.filter {
            $0.isFromRekordbox && !importedKeys.contains("\($0.name)||||\($0.folderPath)")
        }
        if !toRemove.isEmpty {
            playlists.removeAll { p in toRemove.contains(where: { $0.id == p.id }) }
            removedCount = toRemove.count
            for p in toRemove {
                print("[PlaylistStore] Auto-removed Rekordbox playlist no longer in import: '\(p.name)' in '\(p.folderPath)'")
            }
        }

        // Title + artist → id, built once: looking each playlist entry up in the whole library
        // (thousands × thousands) froze the app during a sync. The first track wins, as before.
        var idByName: [String: String] = [:]
        for t in tracks {
            let key = "\(t.title.lowercased())|||\(t.artist.lowercased())"
            if idByName[key] == nil { idByName[key] = t.id }
        }

        for ip in imported {
            let fp = ip.folderPath ?? ""

            // Resolve title+artist → persistent IDs
            let resolvedIDs = ip.tracks.compactMap { idByName["\($0.title.lowercased())|||\($0.artist.lowercased())"] }
            guard !resolvedIDs.isEmpty else { continue }

            // Skip playlists the user has deliberately deleted on the phone
            guard !isBlocklisted(name: ip.name, folderPath: fp) else {
                print("[PlaylistStore] Skipping blocklisted playlist: '\(ip.name)' in '\(fp)'")
                continue
            }

            if let i = playlists.firstIndex(where: { $0.name == ip.name && $0.folderPath == fp }) {
                // Existing playlist — re-resolve track IDs.
                // Preserve any tracks the user added on the phone
                // (those are in trackIDs but NOT in the old rekordboxTrackIDs snapshot).
                let phoneAdded = playlists[i].trackIDs.filter {
                    !playlists[i].rekordboxTrackIDs.contains($0)
                }
                // Deduplicate while preserving order
                var seen = Set<String>()
                let merged = (resolvedIDs + phoneAdded.filter { !resolvedIDs.contains($0) })
                    .filter { seen.insert($0).inserted }
                playlists[i].rekordboxTrackIDs = resolvedIDs
                playlists[i].trackIDs          = merged
                playlists[i].isFromRekordbox   = true
                updatedCount += 1
            } else {
                // New playlist
                var p = Playlist(name: ip.name, folderPath: fp)
                p.trackIDs          = resolvedIDs
                p.rekordboxTrackIDs = resolvedIDs
                p.isFromRekordbox   = true
                playlists.append(p)
                addedCount += 1
            }
        }

        if addedCount > 0 || updatedCount > 0 || removedCount > 0 {
            objectWillChange.send()
            save()
            print("[PlaylistStore] Imported \(addedCount) new + updated \(updatedCount) + removed \(removedCount) Rekordbox playlist(s)")
            try? FileManager.default.removeItem(at: importURL)
        }
    }

    // MARK: – Re-linking (iOS gave tracks new IDs)

    /// IDs used by any playlist, deleted ones included.
    var referencedIDs: Set<String> {
        Set((playlists + deletedRekordboxPlaylists).flatMap { $0.trackIDs + $0.rekordboxTrackIDs })
    }

    func relink(_ moves: [String: String]) {
        func moved(_ ids: [String]) -> [String] {
            var seen = Set<String>()
            return ids.map { moves[$0] ?? $0 }.filter { seen.insert($0).inserted }
        }
        for i in playlists.indices {
            playlists[i].trackIDs          = moved(playlists[i].trackIDs)
            playlists[i].rekordboxTrackIDs = moved(playlists[i].rekordboxTrackIDs)
        }
        for i in deletedRekordboxPlaylists.indices {
            deletedRekordboxPlaylists[i].trackIDs          = moved(deletedRekordboxPlaylists[i].trackIDs)
            deletedRekordboxPlaylists[i].rekordboxTrackIDs = moved(deletedRekordboxPlaylists[i].rekordboxTrackIDs)
        }
        save()
        saveDeleted()
    }

    /// Copy the playlist files to Documents/Backups/. Keeps the last 20 of each.
    /// False only when there was something to copy and it failed.
    func backup(reason: String) -> Bool {
        let fm  = FileManager.default
        let dir = fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        for url in [fileURL, deletedFileURL] where fm.fileExists(atPath: url.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let dest = dir.appendingPathComponent("\(base).\(stamp).\(reason).json")
            do { if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: url, to: dest) } } catch {
                print("[PlaylistStore] Backup failed: \(error)"); return false
            }
            let all = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(base + ".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for old in all.dropLast(20) { try? fm.removeItem(at: old) }
        }
        return true
    }

    // MARK: – Persistence

    private func saveDeleted() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(deletedRekordboxPlaylists) else { return }
        try? data.write(to: deletedFileURL, options: .atomic)
    }

    private func loadDeleted() {
        guard FileManager.default.fileExists(atPath: deletedFileURL.path),
              let data = try? Data(contentsOf: deletedFileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode([Playlist].self, from: data) {
            deletedRekordboxPlaylists = decoded
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(playlists) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode([Playlist].self, from: data) {
            playlists = decoded
        }

        // Migration: old playlists were stored with the full Rekordbox path in name
        // (e.g. "ROOT/Selecta/VDXXL/Dark Groove") before the tree redesign.
        // Split them into name (leaf) + folderPath (parent without ROOT prefix).
        var dirty = false
        for i in playlists.indices {
            let name = playlists[i].name
            guard playlists[i].folderPath.isEmpty,
                  name.contains("/") else { continue }
            let parts = name.components(separatedBy: "/")
            // Strip leading "ROOT" segment if present
            let meaningful = parts.first == "ROOT" ? Array(parts.dropFirst()) : parts
            guard meaningful.count >= 1 else { continue }
            playlists[i].name             = meaningful.last!
            playlists[i].folderPath       = meaningful.dropLast().joined(separator: "/")
            playlists[i].isFromRekordbox  = true   // came from Rekordbox, not phone-created
            dirty = true
        }
        if dirty {
            save()
            print("[PlaylistStore] Migrated \(playlists.count) playlists to tree format")
        }

        // Migration v3: deduplicate trackIDs in all playlists (a bug in earlier
        // resolveImportedPlaylists could produce duplicate IDs on repeated imports).
        let dedupKey = "tagsync_dedupTrackIDs_v1"
        if !UserDefaults.standard.bool(forKey: dedupKey) {
            var dedupDirty = false
            for i in playlists.indices {
                var seen = Set<String>()
                let deduped = playlists[i].trackIDs.filter { seen.insert($0).inserted }
                if deduped.count != playlists[i].trackIDs.count {
                    print("[PlaylistStore] Deduped '\(playlists[i].name)': \(playlists[i].trackIDs.count) → \(deduped.count) tracks")
                    playlists[i].trackIDs = deduped
                    dedupDirty = true
                }
            }
            if dedupDirty { save() }
            UserDefaults.standard.set(true, forKey: dedupKey)
        }

        // Migration v2: older builds ran the path-split migration without setting
        // isFromRekordbox = true, so the flag was saved as false for every playlist.
        // One-time fix: mark all playlists that still have false as Rekordbox-sourced.
        // Going forward, only phone-created playlists (via createPlaylist()) stay false.
        let rkbFlagKey = "tagsync_playlistRkbFlag_v1"
        if !UserDefaults.standard.bool(forKey: rkbFlagKey) {
            var flagDirty = false
            for i in playlists.indices where !playlists[i].isFromRekordbox {
                playlists[i].isFromRekordbox = true
                flagDirty = true
            }
            if flagDirty { save() }
            UserDefaults.standard.set(true, forKey: rkbFlagKey)
            print("[PlaylistStore] Fixed isFromRekordbox flag on \(playlists.count) playlists")
        }
    }
}
