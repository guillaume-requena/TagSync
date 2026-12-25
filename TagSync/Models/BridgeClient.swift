import Foundation
import Network

// MARK: – Wire format (matches tagsync_bridge.py)

struct BridgeChange: Codable, Identifiable {
    struct Tag: Codable, Hashable { let category: String; let name: String }

    var id: String { "\(title)|||\(artist)" }
    let title: String
    let artist: String
    var addTags:    [Tag] = []
    var removeTags: [Tag] = []
    var rating: Int?    = nil
    var genre:  String? = nil
    var label:  String? = nil

    init(title: String, artist: String) { self.title = title; self.artist = artist }

    var isEmpty: Bool {
        addTags.isEmpty && removeTags.isEmpty && rating == nil && genre == nil && label == nil
    }

    private enum CodingKeys: String, CodingKey { case title, artist, addTags, removeTags, rating, genre, label }
}

struct BridgeStatus: Decodable {
    struct LastApply: Decodable { let appliedAt: String; let summary: String }
    let version: Int
    let host: String
    /// Identifies the Rekordbox database the bridge uses (real library vs a test copy).
    let libraryId: String?
    let isCopy: Bool?
    let rekordboxRunning: Bool
    let pendingChanges: Int
    let lastApply: LastApply?
}

struct BridgeLibrary: Decodable {
    struct Playlist: Codable {
        struct Item: Codable { let title: String; let artist: String }
        let name: String
        let folderPath: String
        let tracks: [Item]
    }
    let trackCount: Int
    let tags: [String: TrackTags]
    let playlists: [Playlist]
    let myTags: [String: [String]]
    struct Section: Decodable { let name: String; var rekordboxId: String? = nil; var single: Bool? = nil }
    /// Tag sections and their Rekordbox names (absent with an older bridge).
    let sections: [String: Section]?
    /// The user's labels, chosen in the Mac settings (absent with an older bridge).
    let labels: [String]?
}

enum BridgeError: LocalizedError {
    case noAddress, noToken, badResponse, http(Int, String)

    var errorDescription: String? {
        switch self {
        case .noAddress:   return "No Mac found. Put the iPhone on the same Wi-Fi as the Mac."
        case .noToken:     return "Enter the code shown on the Mac: TagSync › Settings › iPhone."
        case .badResponse: return "Unexpected response from the Mac."
        case .http(401, _): return "The code was refused — check it against TagSync › Settings › iPhone on the Mac."
        case .http(let code, let msg): return "Mac answered \(code): \(msg)"
        }
    }
}

// MARK: – Client

/// Talks to tagsync_bridge.py on the Mac over the local network.
@MainActor
final class BridgeClient: ObservableObject {
    static let shared = BridgeClient()

    // Settings (persisted)
    @Published var token: String         { didSet { defaults.set(token, forKey: Keys.token) } }
    @Published private(set) var lastSync: Date? { didSet { defaults.set(lastSync, forKey: Keys.lastSync) } }

    // Live state
    @Published private(set) var discoveredAddress: String?
    @Published private(set) var status: BridgeStatus?
    @Published private(set) var isBusy = false
    @Published private(set) var message: String?
    @Published private(set) var errorMessage: String?

    private let defaults = UserDefaults.standard
    private var browser: NWBrowser?
    private var resolver: NWConnection?

    private enum Keys {
        /// Typed address of older versions: no longer used (the Mac is found on the network).
        static let oldAddress = "bridge_address"
        /// Last address Bonjour found, used until it finds the Mac again.
        static let lastAddress = "bridge_lastAddress"
        static let token    = "bridge_token"
        static let lastSync = "bridge_lastSync"
        /// Set after the first successful sync: from then on Rekordbox is trusted as the
        /// baseline for tags it removed. Before that, phone tags are never deleted.
        static let baseline = "bridge_baselineEstablished"
        /// libraryId of the Rekordbox database the baseline was built against.
        static let libraryId = "bridge_libraryId"
    }

    private init() {
        defaults.removeObject(forKey: Keys.oldAddress)
        token         = defaults.string(forKey: Keys.token) ?? ""
        lastSync      = defaults.object(forKey: Keys.lastSync) as? Date
    }

    /// Address used for requests: the Mac found on the network (Bonjour), or where it was last
    /// time while it is being looked for.
    var address: String? { discoveredAddress ?? defaults.string(forKey: Keys.lastAddress) }

    var isFirstSync: Bool { !defaults.bool(forKey: Keys.baseline) }

    // MARK: Discovery (Bonjour _tagsync._tcp)

    func startDiscovery() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_tagsync._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let endpoint = results.first?.endpoint else { return }
            Task { @MainActor in self?.resolve(endpoint) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stopDiscovery() {
        browser?.cancel(); browser = nil
        resolver?.cancel(); resolver = nil
    }

    /// Turn a Bonjour service into "ip:port" by briefly connecting to it (IPv4 only, so the
    /// address can go straight into a URL).
    private func resolve(_ endpoint: NWEndpoint) {
        resolver?.cancel()
        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            guard case .ready = state else { return }
            if case .hostPort(let host, let port) = conn.currentPath?.remoteEndpoint {
                var h = "\(host)"
                if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
                Task { @MainActor in
                    self?.discoveredAddress = "\(h):\(port.rawValue)"
                    self?.defaults.set("\(h):\(port.rawValue)", forKey: Keys.lastAddress)
                    await self?.refreshStatus()
                }
            }
            conn.cancel()
        }
        conn.start(queue: .main)
        resolver = conn
    }

    // MARK: Requests

    private func request(_ path: String, method: String = "GET", body: Data? = nil,
                         auth: Bool = true, timeout: TimeInterval = 15) async throws -> Data {
        guard let address, let url = URL(string: "http://\(address)\(path)") else { throw BridgeError.noAddress }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if auth {
            let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { throw BridgeError.noToken }
            req.setValue(t, forHTTPHeaderField: "X-TagSync-Token")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw BridgeError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw BridgeError.http(http.statusCode, msg ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
        return data
    }

    func refreshStatus() async {
        do {
            let data = try await request("/status", auth: false, timeout: 5)
            status = try JSONDecoder().decode(BridgeStatus.self, from: data)
            errorMessage = nil
        } catch {
            status = nil
            if address != nil { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Sync

    /// Changes the phone would send right now (for the preview).
    func pendingChanges() -> [BridgeChange] {
        TagStore.shared.bridgeChanges(tracks: MusicLibrary.shared.tracks)
    }

    /// Pull everything back after iOS changed the track IDs. Nothing to send in that state:
    /// no current track has any stored data. Retried at the next launch if the Mac is away.
    func recoverTags() async {
        startDiscovery()
        for _ in 0..<20 where address == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        // A manual sync may have run meanwhile: then there is nothing left to recover.
        let stored = TagStore.shared.tagMap
        guard pendingChanges().isEmpty,
              MusicLibrary.shared.tracks.allSatisfy({ stored[$0.id] == nil }) else { return }
        await sync()
    }

    /// Full sync: back up phone tags → (first time: safe pull) → push phone edits → pull Rekordbox.
    func sync() async {
        guard !isBusy else { return }
        isBusy = true; errorMessage = nil; message = nil
        defer { isBusy = false }

        let tagStore = TagStore.shared
        let library  = MusicLibrary.shared
        guard !library.tracks.isEmpty else {
            errorMessage = "Your music library isn't loaded yet."
            return
        }

        do {
            // 0. Never touch phone data without a copy.
            guard tagStore.backup(reason: "before-sync") != nil || tagStore.tagMap.isEmpty,
                  PlaylistStore.shared.backup(reason: "before-sync") else {
                errorMessage = "Couldn't back up your tags and playlists — sync cancelled, nothing was changed."
                return
            }

            // 1a. Talking to a different Rekordbox library than last time (e.g. the real one
            //     after testing on a copy)? What the phone knows about "what Rekordbox has"
            //     is then wrong: forget it and do a safe sync, which keeps every phone edit
            //     and sends whatever this library is missing.
            await refreshStatus()
            guard let current = status else { throw BridgeError.noAddress }
            let switchedLibrary = current.libraryId != nil
                && current.libraryId != defaults.string(forKey: Keys.libraryId)
                && !isFirstSync
            if switchedLibrary {
                tagStore.resetRekordboxBaseline()
                defaults.set(false, forKey: Keys.baseline)
            }

            // 1b. First sync: merge Rekordbox in safe mode first, so tags the phone wrongly
            //     believes came from Rekordbox are kept (and pushed) instead of deleted.
            if isFirstSync {
                _ = try await pull(safe: true)
            }

            // 2. Push phone edits.
            let changes = tagStore.bridgeChanges(tracks: library.tracks)
            if !changes.isEmpty {
                let body = try JSONEncoder().encode(["changes": changes])
                _ = try await request("/changes", method: "POST", body: body)
            }

            // 2b. Tracks deleted on the phone go to the Mac's trash (nothing is deleted from
            //     here); the Mac's trash, as it is now, stays hidden on the phone.
            let trashed = try await syncTrash()

            // 3. Pull Rekordbox (the bridge includes still-queued changes in what it returns).
            let matched = try await pull(safe: isFirstSync)

            defaults.set(true, forKey: Keys.baseline)
            defaults.set(current.libraryId, forKey: Keys.libraryId)
            lastSync = Date()
            await refreshStatus()

            var parts = ["\(matched) tracks updated from Rekordbox"]
            if switchedLibrary { parts.insert("New Rekordbox library: safe sync, nothing deleted", at: 0) }
            if !changes.isEmpty { parts.append("\(changes.count) track edit(s) sent") }
            if trashed > 0 { parts.append("\(trashed) morceau\(trashed > 1 ? "x" : "") mis dans la corbeille du Mac") }
            if let s = status, s.pendingChanges > 0, s.rekordboxRunning {
                parts.append("they'll be written to Rekordbox when you close it")
            }
            message = parts.joined(separator: " · ")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Sends the phone's trash to the Mac's and reads what the Mac's trash holds. Returns how
    /// many tracks were sent.
    private func syncTrash() async throws -> Int {
        struct Add: Encodable { let title: String; let artist: String }
        struct Item: Decodable { let title: String; let artist: String }
        struct Reply: Decodable { let trash: [Item] }
        let trash = PhoneTrash.shared
        let sent = trash.pending
        let data: Data
        if sent.isEmpty {
            data = try await request("/trash")
        } else {
            let body = try JSONEncoder().encode(["add": sent.map { Add(title: $0.title, artist: $0.artist) }])
            data = try await request("/trash", method: "POST", body: body)
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        trash.synced(sent: sent, macTrash: reply.trash.map { ($0.title, $0.artist) })
        return sent.count
    }

    /// GET /library and merge it into the phone's tags and playlists.
    private func pull(safe: Bool) async throws -> Int {
        let data = try await request("/library", timeout: 60)
        // A few MB of JSON: decoded off the main thread, so the screen keeps scrolling.
        let lib  = try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(BridgeLibrary.self, from: data)
        }.value
        let library = MusicLibrary.shared

        // The tag editor offers Rekordbox's sections and My Tags.
        let moved = TagDefinitions.shared.update(tags: lib.myTags, sections: lib.sections)
        // The label pickers offer the user's labels (Mac: Settings › Labels).
        if let labels = lib.labels { TrackTagView.knownLabels = labels }

        let matched = TagStore.shared.applyBridgeLibrary(lib.tags,
                                                         tracksByTitleArtist: library.tracksByTitleArtist,
                                                         safe: safe, moved: moved)

        // Playlists: reuse the existing import path (it preserves phone-added tracks).
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url  = docs.appendingPathComponent("tagsync_playlists_import.json")
        try JSONEncoder().encode(lib.playlists).write(to: url, options: .atomic)
        PlaylistStore.shared.resolveImportedPlaylists(using: library.tracks)
        return matched
    }
}
