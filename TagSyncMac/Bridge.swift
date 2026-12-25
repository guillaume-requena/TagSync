import Foundation

// MARK: – Wire format (matches GET /tracks and GET /status in tagsync_bridge.py)

/// A track in the trash. From the Mac it carries the file; from the iPhone only the names
/// (the phone doesn't know where files are), so the Mac finds the track itself.
struct TrashEntry: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let path: String?
    let source: String
    let addedAt: String
    var fromPhone: Bool { source == "phone" }
}

struct Track: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    var album: String
    let bpm: Double
    let key: String
    let duration: Int
    let path: String
    let playable: Bool
    let addedAt: String
    var energy: [String]
    var style: [String]
    var components: [String]
    var situation: [String]
    var rating: Int
    var genre: String
    var label: String

    enum CodingKeys: String, CodingKey {
        case id, title, artist, album, bpm, key, duration, path, playable, addedAt
        case energy, style, components, situation, rating, genre, label
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id         = try c.decode(String.self, forKey: .id)
        title      = try c.decode(String.self, forKey: .title)
        artist     = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        album      = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        bpm        = try c.decodeIfPresent(Double.self, forKey: .bpm) ?? 0
        key        = Self.camelot(try c.decodeIfPresent(String.self, forKey: .key) ?? "")
        duration   = try c.decodeIfPresent(Int.self, forKey: .duration) ?? 0
        path       = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        playable   = try c.decodeIfPresent(Bool.self, forKey: .playable) ?? false
        addedAt    = try c.decodeIfPresent(String.self, forKey: .addedAt) ?? ""
        energy     = try c.decodeIfPresent([String].self, forKey: .energy) ?? []
        style      = try c.decodeIfPresent([String].self, forKey: .style) ?? []
        components = try c.decodeIfPresent([String].self, forKey: .components) ?? []
        situation  = try c.decodeIfPresent([String].self, forKey: .situation) ?? []
        rating     = try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        genre      = try c.decodeIfPresent(String.self, forKey: .genre) ?? ""
        label      = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    }

    /// Some keys come in Open Key notation (Traktor: "10m" / "3d"); show everything as Camelot.
    static func camelot(_ key: String) -> String {
        let k = key.trimmingCharacters(in: .whitespaces)
        guard let last = k.last, last == "m" || last == "d", let n = Int(k.dropLast()), (1...12).contains(n)
        else { return k }
        return "\((n + 6) % 12 + 1)\(last == "m" ? "A" : "B")"
    }

    func tags(_ category: TagCategory) -> [String] {
        switch category {
        case .energy: energy
        case .style: style
        case .components: components
        case .situation: situation
        }
    }

    mutating func setTags(_ tags: [String], for category: TagCategory) {
        switch category {
        case .energy: energy = tags
        case .style: style = tags
        case .components: components = tags
        case .situation: situation = tags
        }
    }

    var allTags: [String] { energy + style + components + situation }
    var tagsText: String { allTags.joined(separator: ", ") }
    var fileURL: URL? { playable ? URL(fileURLWithPath: path) : nil }
    var bpmText: String { bpm > 0 ? String(format: bpm.rounded() == bpm ? "%.0f" : "%.1f", bpm) : "" }
    var durationText: String { Self.format(seconds: Double(duration)) }
    var addedDate: String { String(addedAt.prefix(10)) }

    static func format(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

enum TagCategory: String, CaseIterable, Identifiable {
    case energy, style, components, situation
    var id: String { rawValue }

    /// Rekordbox's name for the section (French while it is still the default one).
    var title: String {
        let (english, french) = switch self {
        case .energy: ("Energy", "Énergie")
        case .style: ("Style", "Style")
        case .components: ("Components", "Éléments")
        case .situation: ("Situation", "Situation")
        }
        guard let name = TagSections.shared.info[self]?.name, !name.isEmpty, name != english else { return french }
        return name
    }
}

/// Which Rekordbox My Tag category each tag section shows (Réglages › Tags).
@Observable final class TagSections {
    static let shared = TagSections()
    struct Info: Decodable, Equatable {
        let name: String
        let rekordboxId: String
        /// One tag per track in this section.
        var single: Bool? = nil
    }
    struct Category: Decodable, Equatable, Identifiable { let id: String; let name: String }
    var info: [TagCategory: Info] = [:]
    var categories: [Category] = []
    var renamed: [TagWarnings.Renamed] = []
}

struct Playlist: Decodable, Identifiable, Hashable {
    let rekordboxId: String?
    let name: String
    let folderPath: String
    var trackIds: [String]
    var pending: Bool

    var id: String { "\(folderPath)/\(name)" }

    enum CodingKeys: String, CodingKey { case id, name, folderPath, trackIds, pending }

    init(name: String, folderPath: String, trackIds: [String], pending: Bool) {
        rekordboxId = nil
        self.name = name; self.folderPath = folderPath; self.trackIds = trackIds; self.pending = pending
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        rekordboxId = try c.decodeIfPresent(String.self, forKey: .id)
        name        = try c.decode(String.self, forKey: .name)
        folderPath  = try c.decodeIfPresent(String.self, forKey: .folderPath) ?? ""
        trackIds    = try c.decodeIfPresent([String].self, forKey: .trackIds) ?? []
        pending     = try c.decodeIfPresent(Bool.self, forKey: .pending) ?? false
    }
}

struct TrackFeed: Decodable {
    let tracks: [Track]
    let playlists: [Playlist]
    let myTags: [String: [String]]
    let tagsyncFolder: String
    let pendingChanges: Int
    var sections: [String: TagSections.Info]? = nil
    var rekordboxCategories: [TagSections.Category]? = nil
    var renamedTags: [TagWarnings.Renamed]? = nil
    /// The user's labels, offered by the label pickers (absent with an older bridge).
    var labels: [String]? = nil
}

struct BridgeStatus: Decodable, Equatable {
    struct LastApply: Decodable, Equatable { let appliedAt: String; let summary: String }
    let host: String
    let rekordboxRunning: Bool
    let pendingChanges: Int
    var conflicts: Int? = nil
    let lastApply: LastApply?
}

/// The phone and the Mac changed the same thing differently; Rekordbox waits until one is picked.
struct Conflict: Decodable, Identifiable, Hashable {
    let key: String
    let title: String
    let artist: String
    let field: String
    let mac: Value
    let phone: Value
    var id: String { key + "#" + field }

    enum Value: Decodable, Hashable, CustomStringConvertible {
        case int(Int), text(String)
        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if let i = try? c.decode(Int.self) { self = .int(i) } else { self = .text(try c.decode(String.self)) }
        }
        var description: String {
            switch self {
            case .int(let i): return String(repeating: "★", count: i) + String(repeating: "☆", count: max(5 - i, 0))
            case .text(let s): return s.isEmpty ? "(vide)" : s
            }
        }
    }

    var fieldTitle: String {
        if field.hasPrefix("tag:") {
            let parts = field.split(separator: ":", maxSplits: 2)
            return "Tag « \(parts.count == 3 ? String(parts[2]) : field) »"
        }
        return ["rating": "Note", "genre": "Genre", "label": "Label", "album": "Album"][field] ?? field
    }
}

enum BridgeError: LocalizedError {
    case notInstalled, http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "Le pont TagSync ne répond pas. Quitte et rouvre TagSync ; si ça continue, regarde ~/Library/Logs/TagSync/bridge.log."
        case .http(let code, let msg):
            return "Le pont a répondu \(code) : \(msg)"
        }
    }
}

// MARK: – Client (the bridge runs on this Mac, started on demand by launchd)

enum BridgeAPI {
    static let base = URL(string: "http://127.0.0.1:8765")!

    static var tokenURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TagSync/data/bridge_token.txt")
    }

    /// The code the iPhone needs once (nil: the bridge isn't installed yet).
    static var phoneCode: String? { try? token() }

    private static func token() throws -> String {
        guard let t = try? String(contentsOf: tokenURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty
        else { throw BridgeError.notInstalled }
        return t
    }

    private static func send(_ path: String, method: String = "GET", body: Encodable? = nil,
                             query: [URLQueryItem] = [],
                             auth: Bool = true, timeout: TimeInterval = 60) async throws -> Data {
        var url = base.appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if auth {
            if (try? token()) == nil {
                // First start: the bridge creates its code when it starts, on the first connection.
                _ = try? await send("/status", auth: false, timeout: 20)
                for _ in 0..<20 where (try? token()) == nil { try? await Task.sleep(for: .milliseconds(250)) }
            }
            req.setValue(try token(), forHTTPHeaderField: "X-TagSync-Token")
        }
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw BridgeError.http(code, msg ?? HTTPURLResponse.localizedString(forStatusCode: code))
        }
        return data
    }

    static func status() async throws -> BridgeStatus {
        try JSONDecoder().decode(BridgeStatus.self, from: try await send("/status", auth: false, timeout: 5))
    }

    static func tracks() async throws -> TrackFeed {
        try JSONDecoder().decode(TrackFeed.self, from: try await send("/tracks"))
    }

    /// Rekordbox's phrase analysis of a track (intro, montée, drop, break…).
    static func sections(for id: String) async throws -> [TrackSection] {
        struct Reply: Decodable { let sections: [TrackSection] }
        let data = try await send("/sections", query: [URLQueryItem(name: "id", value: id)], timeout: 15)
        return try JSONDecoder().decode(Reply.self, from: data).sections
    }

    /// Adds a cover to the track's MP3 (only if it has none).
    static func writeArtwork(id: String, image: Data, album: String? = nil) async throws {
        struct Body: Encodable { let id: String; let image: String; let album: String? }
        _ = try await send("/artwork", method: "POST",
                           body: Body(id: id, image: image.base64EncodedString(), album: album))
    }

    // MARK: Trash (kept by the bridge; nothing is written to Rekordbox until it is emptied)

    struct TrashAdd: Encodable {
        let title: String
        let artist: String
        let path: String
        var source = "mac"
    }

    private struct TrashReply: Decodable { let trash: [TrashEntry] }

    static func trash() async throws -> [TrashEntry] {
        try JSONDecoder().decode(TrashReply.self, from: try await send("/trash", timeout: 15)).trash
    }

    static func trash(add: [TrashAdd]) async throws -> [TrashEntry] {
        let data = try await send("/trash", method: "POST", body: ["add": add], timeout: 15)
        return try JSONDecoder().decode(TrashReply.self, from: data).trash
    }

    static func trash(remove ids: [String]) async throws -> [TrashEntry] {
        let data = try await send("/trash", method: "POST", body: ["remove": ids], timeout: 15)
        return try JSONDecoder().decode(TrashReply.self, from: data).trash
    }

    static func conflicts() async throws -> [Conflict] {
        struct Reply: Decodable { let conflicts: [Conflict] }
        return try JSONDecoder().decode(Reply.self, from: try await send("/conflicts")).conflicts
    }

    static func resolve(_ c: Conflict, keep: String) async throws {
        struct Body: Encodable { let key: String; let field: String; let keep: String }
        _ = try await send("/conflicts/resolve", method: "POST", body: Body(key: c.key, field: c.field, keep: keep))
    }

    struct TagRef: Encodable { let category: String; let name: String }
    struct Change: Encodable {
        let title: String
        let artist: String
        var addTags: [TagRef] = []
        var removeTags: [TagRef] = []
        var rating: Int? = nil
        var genre: String? = nil
        var label: String? = nil
        var album: String? = nil
        /// Removes the track (this file) from Rekordbox and Music.app; the file goes to the Trash.
        var delete: Delete? = nil
        var source = "mac"
    }
    struct Delete: Encodable { let path: String }

    static func send(changes: [Change]) async throws {
        _ = try await send("/changes", method: "POST", body: ["changes": changes])
    }

    /// Tag setup: add, rename or delete a tag, rename a section, or assign it a My Tag category.
    struct TagOp: Encodable {
        let op: String
        let category: String
        var name: String? = nil
        var to: String? = nil
        var on: Bool? = nil
    }

    static func send(_ op: TagOp) async throws {
        _ = try await send("/tagdefs", method: "POST", body: op)
    }

    /// Saves the user's list of labels (a setting: nothing is written to Rekordbox).
    static func saveLabels(_ labels: [String]) async throws -> [String] {
        struct Body: Codable { let labels: [String] }
        let data = try await send("/labels", method: "POST", body: Body(labels: labels))
        return try JSONDecoder().decode(Body.self, from: data).labels
    }

    struct PlaylistOp: Encodable {
        let name: String
        var trackIds: [String]? = nil
        var delete: Bool? = nil
    }

    static func send(playlists: [PlaylistOp]) async throws {
        _ = try await send("/playlists", method: "POST", body: ["playlists": playlists])
    }

    /// Write the queue to Rekordbox now (fails with 409 while Rekordbox is open).
    static func apply() async throws {
        _ = try await send("/apply", method: "POST")
    }
}
