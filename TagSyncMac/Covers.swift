import AppKit
import Foundation

/// Covers found online (Deezer, then iTunes) for tracks whose file has none.
/// Kept on disk next to the bridge data until you write them into the MP3 (or reject them).
@MainActor
@Observable
final class Covers {
    static let shared = Covers()

    struct Found: Codable {
        let source: String        // "Deezer" / "iTunes" / "Bandcamp" / "ta bibliothèque"
        let artist: String
        let title: String
        /// Album of the same release already in your library (with its cover): offered for this track too.
        var album: String? = nil
    }

    private(set) var images: [String: NSImage] = [:]
    private(set) var info: [String: Found] = [:]
    private(set) var searching: Set<String> = []
    private(set) var written: Set<String> = []
    var error: [String: String] = [:]

    private let dir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/TagSync/covers", isDirectory: true)
    private var rejected: Set<String>
    private(set) var notFound: Set<String> = []
    /// Tracks whose file already has a cover (nothing to look for).
    private(set) var hasOwn: Set<String> = []

    private init() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let list = (try? String(contentsOf: dir.appendingPathComponent("rejected.txt"), encoding: .utf8)) ?? ""
        rejected = Set(list.split(separator: "\n").map(String.init))
    }

    private func imageURL(_ id: String) -> URL { dir.appendingPathComponent("\(id).jpg") }
    private func infoURL(_ id: String) -> URL { dir.appendingPathComponent("\(id).json") }

    /// A cover already found earlier (from the disk cache), if any.
    func cached(_ track: Track) -> NSImage? {
        if let img = images[track.id] { return img }
        guard !written.contains(track.id), let data = try? Data(contentsOf: imageURL(track.id)),
              let img = NSImage(data: data) else { return nil }
        images[track.id] = img
        if let d = try? Data(contentsOf: infoURL(track.id)) { info[track.id] = try? JSONDecoder().decode(Found.self, from: d) }
        return img
    }

    /// Looks the track up online if its file has no cover and we haven't already.
    func lookup(_ track: Track) async {
        let id = track.id
        guard track.fileURL != nil, !rejected.contains(id), !notFound.contains(id), !searching.contains(id),
              !hasOwn.contains(id) else { return }
        // The file already has one (maybe written since, outside the app): drop any cover found earlier.
        if await Artwork.image(for: track) != nil { hasOwn.insert(id); forget(id); return }
        guard cached(track) == nil else { return }
        searching.insert(id)
        defer { searching.remove(id) }
        // 1. Another copy of the same track in the library that has a cover (e.g. "X" vs "X (Original Mix)").
        // 2. Online, then: does the library already hold that release (same artist + album) with a cover?
        var hit = await localCopy(of: track)
        if hit == nil, let online = await Self.search(artist: track.artist, title: track.title) {
            hit = await localAlbum(online.1.album, artist: track.artist) ?? (online.0, Found(
                source: online.1.source, artist: online.1.artist, title: online.1.title, album: nil))
        }
        guard let (data, found) = hit, let img = NSImage(data: data) else { notFound.insert(id); return }
        try? data.write(to: imageURL(id))
        try? JSONEncoder().encode(found).write(to: infoURL(id))
        images[id] = img
        info[id] = found
    }

    func retry(_ track: Track) async {
        notFound.remove(track.id)
        await lookup(track)
    }

    // MARK: – Same release already in the library

    private func localCopy(of track: Track) async -> (Data, Found)? {
        let title = Self.words(Self.clean(track.title)), artist = Self.words(track.artist)
        guard !title.isEmpty else { return nil }
        for t in Library.shared.tracks where t.id != track.id
            && Self.words(Self.clean(t.title)) == title && !Self.words(t.artist).isDisjoint(with: artist) {
            if let img = await Artwork.image(for: t), let data = Self.jpeg(img) {
                return (data, Found(source: "ta bibliothèque", artist: t.artist, title: t.title,
                                    album: t.album.isEmpty ? nil : t.album))
            }
        }
        return nil
    }

    private func localAlbum(_ album: String?, artist: String) async -> (Data, Found)? {
        guard let album, !album.isEmpty else { return nil }
        let a = Self.words(album), who = Self.words(artist)
        for t in Library.shared.tracks where !t.album.isEmpty && Self.words(t.album) == a
            && !Self.words(t.artist).isDisjoint(with: who) {
            if let img = await Artwork.image(for: t), let data = Self.jpeg(img) {
                return (data, Found(source: "ta bibliothèque", artist: t.artist, title: t.title, album: t.album))
            }
        }
        return nil
    }

    private nonisolated static func jpeg(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    /// Writes the found cover into the MP3 (through the bridge), and the album if asked.
    func commit(_ track: Track, album: String? = nil) async {
        guard let data = try? Data(contentsOf: imageURL(track.id)) else { return }
        error[track.id] = nil
        do {
            try await BridgeAPI.writeArtwork(id: track.id, image: data, album: album)
            if let album { Library.shared.set(.album, album, for: track.id) }
            written.insert(track.id)
            if let img = images[track.id] { Artwork.store(img, for: track.id) }
            try? FileManager.default.removeItem(at: imageURL(track.id))
            try? FileManager.default.removeItem(at: infoURL(track.id))
        } catch {
            self.error[track.id] = error.localizedDescription
        }
    }

    private func forget(_ id: String) {
        images[id] = nil
        info[id] = nil
        try? FileManager.default.removeItem(at: imageURL(id))
        try? FileManager.default.removeItem(at: infoURL(id))
    }

    /// Wrong cover: forget it and never look this track up again.
    func reject(_ track: Track) {
        forget(track.id)
        rejected.insert(track.id)
        try? rejected.sorted().joined(separator: "\n")
            .write(to: dir.appendingPathComponent("rejected.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: – Search

    nonisolated static func search(artist: String, title: String) async -> (Data, Found)? {
        let cleanTitle = clean(title)
        let query = "\(mainArtist(artist)) \(cleanTitle)"
        if let hit = await deezer(query, artist: artist, title: title) { return hit }
        if let hit = await itunes(query, artist: artist, title: title) { return hit }
        return await bandcamp(query, artist: artist, title: title)
    }

    private nonisolated static func deezer(_ q: String, artist: String, title: String) async -> (Data, Found)? {
        var c = URLComponents(string: "https://api.deezer.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "limit", value: "10")]
        struct Reply: Decodable { let data: [Item] }
        struct Item: Decodable {
            let title: String
            let artist: Artist
            let album: Album
            struct Artist: Decodable { let name: String }
            struct Album: Decodable { let title: String?; let cover_xl: String?; let cover_big: String? }
        }
        guard let (d, _) = try? await URLSession.shared.data(from: c.url!),
              let reply = try? JSONDecoder().decode(Reply.self, from: d) else { return nil }
        guard let best = reply.data.first(where: { matches($0.artist.name, $0.title, artist: artist, title: title) }),
              let s = best.album.cover_xl ?? best.album.cover_big, let url = URL(string: s),
              let (img, _) = try? await URLSession.shared.data(from: url), img.count > 1000 else { return nil }
        return (img, Found(source: "Deezer", artist: best.artist.name, title: best.title, album: best.album.title))
    }

    private nonisolated static func itunes(_ q: String, artist: String, title: String) async -> (Data, Found)? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: q), URLQueryItem(name: "entity", value: "song"),
                        URLQueryItem(name: "limit", value: "10")]
        struct Reply: Decodable { let results: [Item] }
        struct Item: Decodable {
            let trackName: String?; let artistName: String?; let artworkUrl100: String?; let collectionName: String?
        }
        guard let (d, _) = try? await URLSession.shared.data(from: c.url!),
              let reply = try? JSONDecoder().decode(Reply.self, from: d) else { return nil }
        guard let best = reply.results.first(where: {
                  matches($0.artistName ?? "", $0.trackName ?? "", artist: artist, title: title) }),
              let s = best.artworkUrl100?.replacingOccurrences(of: "100x100", with: "600x600"),
              let url = URL(string: s), let (img, _) = try? await URLSession.shared.data(from: url),
              img.count > 1000 else { return nil }
        return (img, Found(source: "iTunes", artist: best.artistName ?? "", title: best.trackName ?? "",
                           album: best.collectionName))
    }

    /// Bandcamp's own search box API (no key). On compilations the track is named "Artist - Title".
    private nonisolated static func bandcamp(_ q: String, artist: String, title: String) async -> (Data, Found)? {
        var req = URLRequest(url: URL(string: "https://bandcamp.com/api/bcsearch_public_api/1/autocomplete_elastic")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["search_text": q, "search_filter": "t",
                                                                    "full_page": false])
        struct Reply: Decodable { let auto: Auto; struct Auto: Decodable { let results: [Item] } }
        struct Item: Decodable { let name: String; let band_name: String?; let art_id: Int?; let album_name: String? }
        guard let (d, _) = try? await URLSession.shared.data(for: req),
              let reply = try? JSONDecoder().decode(Reply.self, from: d) else { return nil }
        for item in reply.auto.results {
            guard let art = item.art_id else { continue }
            let parts = item.name.components(separatedBy: " - ")
            let (a, t) = parts.count >= 2 ? (parts[0], parts.dropFirst().joined(separator: " - "))
                                          : (item.band_name ?? "", item.name)
            guard matches(a, t, artist: artist, title: title),
                  let url = URL(string: "https://f4.bcbits.com/img/a\(art)_16.jpg"),
                  let (img, _) = try? await URLSession.shared.data(from: url), img.count > 1000 else { continue }
            return (img, Found(source: "Bandcamp", artist: a, title: t, album: item.album_name))
        }
        return nil
    }

    // MARK: – Matching: the found song must really be ours

    nonisolated static func matches(_ candArtist: String, _ candTitle: String, artist: String, title: String) -> Bool {
        let a1 = words(artist), a2 = words(candArtist)
        let artistOK = !a1.isEmpty && !a2.isEmpty && Double(a1.intersection(a2).count) / Double(min(a1.count, a2.count)) >= 0.6
        let t1 = words(clean(title)), t2 = words(clean(candTitle))
        let titleOK = !t1.isEmpty && !t2.isEmpty && Double(t1.intersection(t2).count) / Double(max(t1.count, t2.count)) >= 0.6
        return artistOK && titleOK
    }

    /// "Glass Mistress (Original Mix) [FREE DL]" → "Glass Mistress"; keeps real remix names.
    nonisolated static func clean(_ title: String) -> String {
        var t = title
        for junk in ["original mix", "extended mix", "free dl", "free download", "radio edit", "original"] {
            t = t.replacingOccurrences(of: "(\(junk))", with: "", options: .caseInsensitive)
                 .replacingOccurrences(of: "[\(junk)]", with: "", options: .caseInsensitive)
        }
        t = t.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    private nonisolated static func mainArtist(_ a: String) -> String {
        a.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespaces) ?? a
    }

    private nonisolated static func words(_ s: String) -> Set<String> {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return Set(folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                   .filter { !["the", "feat", "ft", "and", "mix", "remix"].contains($0) })
    }
}
