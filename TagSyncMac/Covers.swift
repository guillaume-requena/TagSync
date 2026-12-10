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
    /// Lookups under way, from their very start (`searching` only shows the online part).
    @ObservationIgnored private var checking: Set<String> = []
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
        // Claimed before the first wait: selecting a track and playing it both ask, and two searches at
        // once could end with one finding the cover and the other saying « pas de pochette trouvée ».
        guard !checking.contains(id) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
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
        guard let (data, found) = hit, let img = NSImage(data: data) else {
            if images[id] == nil { notFound.insert(id) }
            return
        }
        notFound.remove(id)
        try? data.write(to: imageURL(id))
        try? JSONEncoder().encode(found).write(to: infoURL(id))
        images[id] = img
        info[id] = found
    }

    // MARK: – From a link you paste (a SoundCloud page, or an image's address)

    /// The cover of a SoundCloud track (its official oEmbed answer), or any image on the web.
    /// Kept like a cover found online: shown under the artwork with « Écrire dans le MP3 ».
    func fromLink(_ track: Track, link: String) async {
        let id = track.id
        error[id] = nil
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host != nil else {
            error[id] = "Colle un lien SoundCloud, Spotify ou YouTube, ou l'adresse d'une image."
            return
        }
        searching.insert(id)
        defer { searching.remove(id) }
        guard let (data, found) = await Self.cover(at: url, for: track), let img = NSImage(data: data) else {
            error[id] = "Pas de pochette à cette adresse."
            return
        }
        notFound.remove(id)
        if rejected.remove(id) != nil {
            try? rejected.sorted().joined(separator: "\n")
                .write(to: dir.appendingPathComponent("rejected.txt"), atomically: true, encoding: .utf8)
        }
        try? data.write(to: imageURL(id))
        try? JSONEncoder().encode(found).write(to: infoURL(id))
        images[id] = img
        info[id] = found
    }

    private nonisolated static func cover(at url: URL, for track: Track) async -> (Data, Found)? {
        let host = url.host?.lowercased() ?? ""
        if host == "soundcloud.com" || host.hasSuffix(".soundcloud.com") {
            var c = URLComponents(string: "https://soundcloud.com/oembed")!
            c.queryItems = [.init(name: "format", value: "json"), .init(name: "url", value: url.absoluteString)]
            guard let (d, _) = try? await URLSession.shared.data(from: c.url!),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  var thumb = j["thumbnail_url"] as? String, !thumb.contains("placeholder") else { return nil }
            // The biggest size SoundCloud serves for every track.
            for small in ["-large.", "-t300x300.", "-t200x200.", "-crop."] {
                thumb = thumb.replacingOccurrences(of: small, with: "-t500x500.")
            }
            guard let imageURL = URL(string: thumb), let (img, _) = try? await URLSession.shared.data(from: imageURL),
                  img.count > 1000 else { return nil }
            let author = j["author_name"] as? String ?? ""
            var title = j["title"] as? String ?? ""
            if !author.isEmpty, title.hasSuffix(" by \(author)") { title = String(title.dropLast(author.count + 4)) }
            return (img, Found(source: "SoundCloud", artist: author, title: title))
        }
        if host == "open.spotify.com" || host == "spotify.link" {
            // Official oEmbed: a 300×300 cover; the same image id with another prefix is the 640×640 one.
            var c = URLComponents(string: "https://open.spotify.com/oembed")!
            c.queryItems = [.init(name: "url", value: url.absoluteString)]
            guard let (d, _) = try? await URLSession.shared.data(from: c.url!),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let thumb = j["thumbnail_url"] as? String else { return nil }
            let big = thumb.replacingOccurrences(of: "ab67616d00001e02", with: "ab67616d0000b273")
            var img: Data?
            for s in [big, thumb] {
                if let u = URL(string: s), let (data, _) = try? await URLSession.shared.data(from: u), data.count > 1000 {
                    img = data
                    break
                }
            }
            guard let img else { return nil }
            return (img, Found(source: "Spotify", artist: track.artist, title: j["title"] as? String ?? track.title))
        }
        if host.hasSuffix("youtube.com") || host == "youtu.be" {
            // Official oEmbed for the video's frame, at its biggest (1280×720 when there is one);
            // a track uploaded as a still: the cover is cut out of the black bars, as a square.
            var c = URLComponents(string: "https://www.youtube.com/oembed")!
            c.queryItems = [.init(name: "format", value: "json"), .init(name: "url", value: url.absoluteString)]
            guard let (d, _) = try? await URLSession.shared.data(from: c.url!),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let thumb = j["thumbnail_url"] as? String else { return nil }
            var frame: Data?
            for s in [thumb.replacingOccurrences(of: "hqdefault", with: "maxresdefault"), thumb] {
                if let u = URL(string: s), let (data, r) = try? await URLSession.shared.data(from: u),
                   (r as? HTTPURLResponse)?.statusCode == 200, data.count > 1000 {
                    frame = data
                    break
                }
            }
            guard let frame, let square = squareCover(frame) else { return nil }
            return (square, Found(source: "YouTube", artist: j["author_name"] as? String ?? "",
                                  title: j["title"] as? String ?? track.title))
        }
        // Anything else: the address of an image.
        guard let (d, resp) = try? await URLSession.shared.data(from: url),
              resp.mimeType?.hasPrefix("image/") == true, d.count > 1000 else { return nil }
        return (d, Found(source: host, artist: track.artist, title: track.title))
    }

    /// A video frame (16:9, often a cover on black bars): the cover inside, as a square JPEG.
    nonisolated static func squareCover(_ data: Data) -> Data? {
        guard let src = NSBitmapImageRep(data: data)?.cgImage else { return nil }
        let w = src.width, h = src.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        func dark(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return Int(px[i]) * 3 + Int(px[i + 1]) * 6 + Int(px[i + 2]) < 10 * 45
        }
        // Rows/columns that are almost all dark are bars (a small watermark doesn't stop that).
        func darkRow(_ y: Int, _ x0: Int, _ x1: Int) -> Bool {
            (x0..<x1).filter { dark($0, y) }.count * 10 >= (x1 - x0) * 9
        }
        func darkCol(_ x: Int, _ y0: Int, _ y1: Int) -> Bool {
            (y0..<y1).filter { dark(x, $0) }.count * 10 >= (y1 - y0) * 9
        }
        var x0 = 0, x1 = w, y0 = 0, y1 = h
        while x1 - x0 > w / 4, darkCol(x0, y0, y1) { x0 += 1 }
        while x1 - x0 > w / 4, darkCol(x1 - 1, y0, y1) { x1 -= 1 }
        while y1 - y0 > h / 4, darkRow(y0, x0, x1) { y0 += 1 }
        while y1 - y0 > h / 4, darkRow(y1 - 1, x0, x1) { y1 -= 1 }
        // Again, now that the other sides are known (corners no longer count).
        while x1 - x0 > w / 4, darkCol(x0, y0, y1) { x0 += 1 }
        while x1 - x0 > w / 4, darkCol(x1 - 1, y0, y1) { x1 -= 1 }
        let side = min(x1 - x0, y1 - y0)
        let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
        // Pixel rows run top-down in this buffer, as in the image.
        let rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        guard let cut = src.cropping(to: rect) else { return nil }
        return NSBitmapImageRep(cgImage: cut).representation(using: .jpeg, properties: [.compressionFactor: 0.92])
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
