import AppKit
import Observation

/// A Rekordbox USB key: its playlists, read from PIONEER/rekordbox/export.pdb (the database the
/// CDJs read). Read only: Rekordbox stays the only one writing to the key. A copy of the export is
/// kept, so the key's playlists stay visible once it is unplugged.
struct USBKey: Identifiable {
    let name: String
    /// When Rekordbox last wrote the export TagSync read.
    let readAt: Date
    /// Plugged in now; otherwise shown from the copy.
    var connected: Bool
    /// Last time the key was seen plugged in.
    var lastSeen: Date
    /// Playlists of the key, with their tracks matched to the Rekordbox library.
    var playlists: [Playlist]
    /// Tracks of the key that aren't in the library any more (or were renamed since the export).
    var unmatched: [String: [PDB.Track]]  // playlist id → tracks
    var trackCount: Int
    /// Every track file on the key (title + artist, squashed), playlist or not.
    var files: Set<String> = []
    /// How the key names each library track it holds (library id → key's track): the CDJs show
    /// these, so a title or artist changed in Rekordbox since the export is out of date on the key.
    var keyTracks: [String: PDB.Track] = [:]

    var id: String { name }
    /// Prefix of the playlists' folderPath, so their ids never collide with Rekordbox's.
    var prefix: String { "usb:\(name)" }

    func rekordboxPath(_ p: Playlist) -> String {
        p.folderPath == prefix ? "" : String(p.folderPath.dropFirst(prefix.count + 1))
    }
}

/// Tracks that differ between a playlist on the key and the same playlist in Rekordbox.
struct KeyDiff {
    struct Item {
        let title: String
        let artist: String
        /// For a track to export: its file is already on the key (just not in this playlist).
        var fileOnKey = false
    }
    /// In Rekordbox, not on the key yet.
    var toExport: [Item] = []
    /// On the key, no longer in the Rekordbox playlist.
    var onlyOnKey: [Item] = []
    /// Same track, but its title or artist changed in Rekordbox since the export: the CDJs still
    /// show the old one (Rekordbox's sync doesn't rewrite tracks already on the key).
    var renamed: [(old: Item, now: Item)] = []

    var isEmpty: Bool { toExport.isEmpty && onlyOnKey.isEmpty && renamed.isEmpty }

    /// A track of the key under its old name: same title letters, or one title inside the other
    /// ("Chosen Family Feud - Roza Terenzi & D. Tiffany", "Maara - Take the Wheel…") with a shared artist.
    static func sameTrack(old: PDB.Track, now: Track) -> Bool {
        let a = squash(old.title), b = squash(now.title)
        if a == b { return true }
        guard min(a.count, b.count) >= 5, a.contains(b) || b.contains(a) else { return false }
        let oldArtists = artists(old.artist), nowArtists = artists(now.artist)
        return oldArtists.contains { o in nowArtists.contains { o.contains($0) || $0.contains(o) } }
    }

    private static func artists(_ s: String) -> [String] {
        s.replacingOccurrences(of: " & ", with: ",").replacingOccurrences(of: "/", with: ",")
            .split(separator: ",").map { squash(String($0)) }.filter { !$0.isEmpty }
    }

    static func squash(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}

/// How a playlist of the key compares with the same playlist in Rekordbox.
enum USBState {
    case same, different, notInRekordbox, duplicate
}

@MainActor
@Observable
final class USBKeys {
    static let shared = USBKeys()
    /// Plugged-in keys first.
    private(set) var keys: [USBKey] = []
    private var stamps: [String: Date] = [:]      // volume path → export date read
    private var observers: [NSObjectProtocol] = []

    /// ~/Library/Application Support/TagSync/usb/<name>.pdb + <name>.json
    nonisolated private static let cacheDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/TagSync/usb", isDirectory: true)

    /// A key TagSync leaves alone (a backup key, say), remembered by its volume UUID (or its name
    /// when it wasn't plugged in), shown under its name in Settings › Clés USB.
    struct IgnoredKey: Codable, Identifiable, Hashable {
        let id: String
        let name: String
    }

    private(set) var ignored: [IgnoredKey] = {
        guard let data = UserDefaults.standard.data(forKey: "ignoredUSBKeys") else { return [] }
        return (try? JSONDecoder().decode([IgnoredKey].self, from: data)) ?? []
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(ignored), forKey: "ignoredUSBKeys") }
    }
    /// Volume UUID of each plugged-in key, by name.
    private var volumeIDs: [String: String] = [:]

    /// Stop showing this key, now and whenever it is plugged in again; its copy is deleted.
    func ignore(_ key: USBKey) {
        let id = volumeIDs[key.name] ?? key.name
        if !ignored.contains(where: { $0.id == id }) { ignored.append(IgnoredKey(id: id, name: key.name)) }
        for ext in ["pdb", "json"] {
            try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent("\(key.name).\(ext)"))
        }
        keys.removeAll { $0.name == key.name }
    }

    /// Follow an ignored key again (read at once if it is plugged in).
    func unignore(_ key: IgnoredKey) {
        ignored.removeAll { $0.id == key.id }
        rescan(force: true)
    }

    private struct Meta: Codable, Sendable {
        let name: String
        let readAt: Date
        var lastSeen: Date
    }

    private init() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { USBKeys.shared.rescan() }
            })
        }
        // Back in the app (e.g. after exporting from Rekordbox): reread a key that changed.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { USBKeys.shared.rescan() }
        })
    }

    func playlist(_ id: String) -> Playlist? {
        for k in keys { if let p = k.playlists.first(where: { $0.id == id }) { return p } }
        return nil
    }

    /// Reads the plugged-in Rekordbox keys whose export changed, and the copies of the others.
    /// `force`: match every key against the library again (it changed).
    func rescan(force: Bool = false) {
        let library = Library.shared
        guard library.loadedOnce else { return }
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                             options: [.skipHiddenVolumes]) ?? []
        let found = volumes.compactMap { v -> (URL, URL, Date)? in
            let pdb = v.appendingPathComponent("PIONEER/rekordbox/export.pdb")
            guard let date = (try? pdb.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate else { return nil }
            let uuid = (try? v.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
            if let uuid {
                if ignored.contains(where: { $0.id == uuid }) { return nil }
                volumeIDs[v.lastPathComponent] = uuid
            }
            return (v, pdb, date)
        }
        let mounted = Set(found.map { $0.0.lastPathComponent })
        stamps = stamps.filter { s in found.contains { $0.0.path == s.key } }
        // Unplugged: keep showing it, from the copy.
        for i in keys.indices where keys[i].connected && !mounted.contains(keys[i].name) {
            keys[i].connected = false
            keys[i].lastSeen = .now
            Self.saveMeta(keys[i])
        }
        for i in keys.indices where keys[i].connected { keys[i].lastSeen = .now }

        let index = TrackIndex(library.tracks)
        for (volume, pdb, date) in found where force || stamps[volume.path] != date {
            stamps[volume.path] = date
            let name = volume.lastPathComponent
            Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: pdb),
                      let export = try? PDB.read(data) else { return }
                USBKeys.saveCopy(data, name: name)
                await MainActor.run {
                    let key = USBKeys.build(export, name: name, readAt: date, connected: true,
                                            lastSeen: .now, index: index)
                    USBKeys.shared.put(key)
                    USBKeys.saveMeta(key)
                }
            }
        }
        // Keys seen before: shown from their copy.
        for meta in Self.cachedMetas() where !mounted.contains(meta.name) && !ignored.contains(where: { $0.id == meta.name })
            && (force || !keys.contains { $0.name == meta.name }) {
            let file = Self.cacheDir.appendingPathComponent("\(meta.name).pdb")
            Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: file), let export = try? PDB.read(data) else { return }
                await MainActor.run {
                    let keys = USBKeys.shared
                    // Plugged in meanwhile: the live read wins.
                    if keys.keys.contains(where: { $0.name == meta.name && $0.connected }) { return }
                    let lastSeen = keys.keys.first { $0.name == meta.name }?.lastSeen ?? meta.lastSeen
                    keys.put(USBKeys.build(export, name: meta.name, readAt: meta.readAt, connected: false,
                                           lastSeen: lastSeen, index: index))
                }
            }
        }
    }

    /// The Rekordbox library changed (renames, new playlists): match the keys again.
    func libraryChanged() { rescan(force: true) }

    /// Deletes the copy of an unplugged key.
    func forget(_ key: USBKey) {
        guard !key.connected else { return }
        for ext in ["pdb", "json"] {
            try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent("\(key.name).\(ext)"))
        }
        keys.removeAll { $0.name == key.name }
    }

    private func put(_ key: USBKey) {
        if let i = keys.firstIndex(where: { $0.name == key.name }) { keys[i] = key } else { keys.append(key) }
        keys.sort { a, b in a.connected != b.connected ? a.connected : a.lastSeen > b.lastSeen }
    }

    nonisolated private static func saveCopy(_ data: Data, name: String) {
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? data.write(to: cacheDir.appendingPathComponent("\(name).pdb"), options: .atomic)
    }

    private static func saveMeta(_ key: USBKey) {
        let meta = Meta(name: key.name, readAt: key.readAt, lastSeen: key.lastSeen)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if let json = try? JSONEncoder().encode(meta) {
            try? json.write(to: cacheDir.appendingPathComponent("\(key.name).json"), options: .atomic)
        }
    }

    private static func cachedMetas() -> [Meta] {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap {
            (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
        }.filter { FileManager.default.fileExists(atPath: cacheDir.appendingPathComponent("\($0.name).pdb").path) }
    }

    private static func build(_ export: PDB.Export, name: String, readAt: Date, connected: Bool,
                              lastSeen: Date, index: TrackIndex) -> USBKey {
        let prefix = "usb:\(name)"
        func folderPath(_ id: UInt32) -> String {
            var parts: [String] = []
            var cur = id, guardCount = 0
            while cur != 0, let n = export.nodes[cur], guardCount < 64 {
                parts.insert(n.name, at: 0); cur = n.parent; guardCount += 1
            }
            return ([prefix] + parts).joined(separator: "/")
        }
        // Rekordbox order: parent, then sort order.
        let ordered = export.nodes.sorted { a, b in
            a.value.parent != b.value.parent ? a.value.parent < b.value.parent : a.value.sort < b.value.sort
        }
        var playlists: [Playlist] = []
        var unmatched: [String: [PDB.Track]] = [:]
        var keyTracks: [String: PDB.Track] = [:]
        for (id, node) in ordered where !node.isFolder {
            let entries = (export.entries[id] ?? []).sorted { $0.index < $1.index }
            var ids: [String] = []
            var missing: [PDB.Track] = []
            for e in entries {
                guard let t = export.tracks[e.trackId] else { continue }
                if let libId = index.match(t) { ids.append(libId); keyTracks[libId] = t } else { missing.append(t) }
            }
            let p = Playlist(name: node.name, folderPath: folderPath(node.parent), trackIds: ids, pending: false)
            playlists.append(p)
            if !missing.isEmpty { unmatched[p.id] = missing }
        }
        return USBKey(name: name, readAt: readAt, connected: connected, lastSeen: lastSeen,
                      playlists: playlists, unmatched: unmatched, trackCount: export.tracks.count,
                      files: Set(export.tracks.values.map { KeyDiff.squash($0.title + $0.artist) }),
                      keyTracks: keyTracks)
    }

    func state(of p: Playlist, in key: USBKey) -> USBState {
        if key.playlists.filter({ $0.folderPath == p.folderPath && $0.name == p.name }).count > 1 { return .duplicate }
        guard let d = diff(p, in: key) else { return .notInRekordbox }
        return d.isEmpty ? .same : .different
    }

    /// The Rekordbox playlist a key playlist stands for.
    func rekordboxPlaylist(for p: Playlist, in key: USBKey) -> Playlist? {
        let path = key.rekordboxPath(p)
        return Library.shared.playlists.first { $0.folderPath == path && $0.name == p.name }
    }

    /// Which tracks differ between the key's playlist and Rekordbox's (order ignored).
    func diff(_ p: Playlist, in key: USBKey) -> KeyDiff? {
        guard let rb = rekordboxPlaylist(for: p, in: key) else { return nil }
        let library = Library.shared
        let onKey = Set(p.trackIds), inRB = Set(rb.trackIds)
        var toExport = rb.trackIds.filter { !onKey.contains($0) }.compactMap { library.byId[$0] }
        var d = KeyDiff()
        d.onlyOnKey = p.trackIds.filter { !inRB.contains($0) }.compactMap { library.byId[$0] }
            .map { KeyDiff.Item(title: $0.title, artist: $0.artist) }
        // Same file, but the key still has its old title or artist.
        for id in p.trackIds where inRB.contains(id) {
            guard let t = key.keyTracks[id], let now = library.byId[id] else { continue }
            let clean = { (s: String) in s.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping }
            if clean(t.title) != clean(now.title) || clean(t.artist) != clean(now.artist) {
                d.renamed.append((KeyDiff.Item(title: t.title, artist: t.artist),
                                  KeyDiff.Item(title: now.title, artist: now.artist)))
            }
        }
        // Renamed since the export ("Title - X Remix" → "Title (X Remix)"): same letters, in order.
        for t in key.unmatched[p.id] ?? [] {
            if let i = toExport.firstIndex(where: { KeyDiff.sameTrack(old: t, now: $0) }) {
                d.renamed.append((KeyDiff.Item(title: t.title, artist: t.artist),
                                  KeyDiff.Item(title: toExport[i].title, artist: toExport[i].artist)))
                toExport.remove(at: i)
            } else {
                d.onlyOnKey.append(KeyDiff.Item(title: t.title, artist: t.artist))
            }
        }
        d.toExport = toExport.map {
            KeyDiff.Item(title: $0.title, artist: $0.artist,
                         fileOnKey: key.files.contains(KeyDiff.squash($0.title + $0.artist)))
        }
        return d
    }

    /// The key's version of a Rekordbox playlist, if the key holds it.
    func onKey(_ rb: Playlist, in k: USBKey) -> Playlist? {
        let path = rb.folderPath.isEmpty ? k.prefix : "\(k.prefix)/\(rb.folderPath)"
        return k.playlists.first { $0.folderPath == path && $0.name == rb.name }
    }
}

/// Finds a key's track in the library: same title + artist, else same file name.
struct TrackIndex: Sendable {
    private var byPlace: [String: String] = [:]
    private var byTitleArtist: [String: String] = [:]
    private var byFile: [String: String] = [:]

    init(_ tracks: [Track]) {
        for t in tracks {
            byPlace[Self.place(t.path)] = byPlace[Self.place(t.path)] ?? t.id
            byTitleArtist[Self.key(t.title, t.artist)] = byTitleArtist[Self.key(t.title, t.artist)] ?? t.id
            let file = Self.norm((t.path as NSString).lastPathComponent)
            byFile[file] = byFile[file] ?? t.id
        }
    }

    /// Same place first (artist/album/file: tells apart two copies of one track, "… 1.mp3"),
    /// then same title + artist (file renamed since the export), then same file name.
    func match(_ t: PDB.Track) -> String? {
        byPlace[Self.place(t.path)] ?? byTitleArtist[Self.key(t.title, t.artist)]
            ?? byFile[Self.norm((t.path as NSString).lastPathComponent)]
    }

    /// The last three path components: "WILDERÍCH/Dancing In The Dark/01 Dancing In The Dark 1.mp3".
    private static func place(_ path: String) -> String {
        norm(path.split(separator: "/").suffix(3).joined(separator: "/"))
    }

    private static func norm(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }

    private static func key(_ title: String, _ artist: String) -> String {
        "\(norm(title.trimmingCharacters(in: .whitespaces)))\u{1F}\(norm(artist.trimmingCharacters(in: .whitespaces)))"
    }
}

/// Reader for export.pdb ("DeviceSQL"), after Deep Symmetry's crate-digger documentation.
/// Only what the app needs: tracks (title, artist, path), the playlist tree and its entries.
enum PDB {
    struct Track: Sendable { let title: String; let artist: String; let path: String }
    struct Node: Sendable { let parent: UInt32; let sort: UInt32; let isFolder: Bool; let name: String }
    struct Entry: Sendable { let index: UInt32; let trackId: UInt32 }
    struct Export: Sendable {
        var tracks: [UInt32: Track] = [:]
        var nodes: [UInt32: Node] = [:]
        var entries: [UInt32: [Entry]] = [:]
    }
    struct Bad: Error {}

    static func read(_ data: Data) throws -> Export {
        let b = [UInt8](data)
        guard b.count > 0x1c else { throw Bad() }
        let pageLen = Int(u32(b, 4)), tableCount = Int(u32(b, 8))
        guard pageLen >= 0x100, tableCount < 64 else { throw Bad() }
        var tables: [UInt32: (UInt32, UInt32)] = [:]
        for i in 0..<tableCount {
            let o = 0x1c + i * 16
            guard o + 16 <= b.count else { throw Bad() }
            tables[u32(b, o)] = (u32(b, o + 8), u32(b, o + 12))
        }
        var out = Export()
        var artists: [UInt32: String] = [:]
        var trackArtist: [UInt32: (String, UInt32, String)] = [:]
        if let (f, l) = tables[2] {
            rows(b, pageLen, f, l) { r in
                let sub = u16(b, r), id = u32(b, r + 4)
                let nameOfs = sub == 0x64 ? Int(u16(b, r + 0x0a)) : Int(b[r + 9])
                artists[id] = string(b, r + nameOfs)
            }
        }
        if let (f, l) = tables[0] {
            rows(b, pageLen, f, l) { r in
                guard r + 0x5e + 42 <= b.count else { return }
                let id = u32(b, r + 0x48), artistId = u32(b, r + 0x44)
                let ofs = (0..<21).map { Int(u16(b, r + 0x5e + 2 * $0)) }
                trackArtist[id] = (string(b, r + ofs[17]), artistId, string(b, r + ofs[20]))
            }
        }
        for (id, t) in trackArtist { out.tracks[id] = Track(title: t.0, artist: artists[t.1] ?? "", path: t.2) }
        if let (f, l) = tables[7] {
            rows(b, pageLen, f, l) { r in
                out.nodes[u32(b, r + 0x0c)] = Node(parent: u32(b, r), sort: u32(b, r + 8),
                                                  isFolder: u32(b, r + 0x10) != 0, name: string(b, r + 0x14))
            }
        }
        if let (f, l) = tables[8] {
            rows(b, pageLen, f, l) { r in
                out.entries[u32(b, r + 8), default: []].append(Entry(index: u32(b, r), trackId: u32(b, r + 4)))
            }
        }
        return out
    }

    /// Calls `body` with the offset of every live row of a table (pages chained first → last).
    private static func rows(_ b: [UInt8], _ pageLen: Int, _ first: UInt32, _ last: UInt32, _ body: (Int) -> Void) {
        var seen = Set<UInt32>(), page = first
        while seen.insert(page).inserted {
            let base = Int(page) * pageLen
            guard base + pageLen <= b.count else { return }
            let flags = b[base + 0x1b]
            // Row offsets ever used on the page: 13 bits at 0x18 (deleted rows keep their offset,
            // with their "present" bit cleared, so the live-row counts would cut the list short).
            let n = (Int(b[base + 0x18]) | Int(b[base + 0x19]) << 8) & 0x1fff
            if flags & 0x40 == 0, n > 0 {
                for g in 0..<((n + 15) / 16) {
                    let end = base + pageLen - g * 0x24
                    let present = u16(b, end - 4)
                    for i in 0..<16 where g * 16 + i < n && present & (1 << i) != 0 {
                        let r = base + 0x28 + Int(u16(b, end - 6 - 2 * i))
                        if r < base + pageLen { body(r) }
                    }
                }
            }
            if page == last { return }
            page = u32(b, base + 0x0c)
        }
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        o + 2 <= b.count ? UInt16(b[o]) | UInt16(b[o + 1]) << 8 : 0
    }
    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        o + 4 <= b.count ? UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 : 0
    }

    /// DeviceSQL string: short ASCII, long ASCII or long UTF-16LE.
    private static func string(_ b: [UInt8], _ o: Int) -> String {
        guard o < b.count else { return "" }
        let kind = b[o]
        if kind & 1 == 1 {
            let n = Int(kind >> 1) - 1
            guard n > 0, o + 1 + n <= b.count else { return "" }
            return String(decoding: b[(o + 1)..<(o + 1 + n)], as: UTF8.self)
        }
        let len = Int(u16(b, o + 1))
        guard len >= 4, o + len <= b.count else { return "" }
        let body = Array(b[(o + 4)..<(o + len)])
        if kind == 0x90 {
            let units = stride(from: 0, to: body.count - 1, by: 2).map { UInt16(body[$0]) | UInt16(body[$0 + 1]) << 8 }
            return String(decoding: units, as: UTF16.self)
        }
        return String(decoding: body, as: UTF8.self)
    }
}
