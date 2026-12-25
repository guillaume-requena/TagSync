import SwiftUI

/// A Rekordbox playlist folder ("Selecta/Brunch" → Selecta › Brunch).
struct PlaylistFolder: Identifiable {
    let id: String          // full path
    let name: String
    var folders: [PlaylistFolder] = []
    var playlists: [Playlist] = []

    /// Every playlist inside, sub-folders included.
    var allPlaylists: [Playlist] { playlists + folders.flatMap(\.allPlaylists) }

    func contains(_ playlistIds: Set<String>) -> Bool {
        playlists.contains { playlistIds.contains($0.id) } || folders.contains { $0.contains(playlistIds) }
    }

    /// Build the tree from each playlist's folderPath, keeping Rekordbox order.
    static func tree(_ playlists: [Playlist]) -> PlaylistFolder {
        var root = PlaylistFolder(id: "", name: "")
        for p in playlists {
            let parts = p.folderPath.split(separator: "/").map(String.init)
            root.insert(p, at: parts[...], prefix: "")
        }
        return root
    }

    private mutating func insert(_ p: Playlist, at parts: ArraySlice<String>, prefix: String) {
        guard let head = parts.first else { playlists.append(p); return }
        let path = prefix.isEmpty ? head : "\(prefix)/\(head)"
        if let i = folders.firstIndex(where: { $0.id == path }) {
            folders[i].insert(p, at: parts.dropFirst(), prefix: path)
        } else {
            var f = PlaylistFolder(id: path, name: head)
            f.insert(p, at: parts.dropFirst(), prefix: path)
            folders.append(f)
        }
    }
}

struct SidebarView: View {
    @Bindable var library = Library.shared
    var player = Player.shared
    var usb = USBKeys.shared
    /// Drive button in the Rekordbox header: playlists not up to date on the USB key light up in orange.
    @AppStorage("showKeyDiff") private var showKey = false
    @State private var showKeyInfo = false
    /// Folder 🔄 clicked: its playlists not up to date on the key, one tab each.
    @State private var folderDiff: FolderDiff?
    private var activeKey: USBKey? { showKey ? usb.keys.first : nil }
    @State private var showNewSet = false
    @State private var newName = ""
    /// Open folders, remembered between launches ("\n"-separated paths).
    @AppStorage("expandedFolders") private var expandedStore = ""

    /// Playlists that contain the track playing (shown in blue, like on the iPhone).
    private var playingIn: Set<String> {
        guard let id = player.current?.id else { return [] }
        return Set(library.playlists.filter { $0.trackIds.contains(id) }.map(\.id))
    }

    /// Tracks left to tag today for the day's goal (nothing once it is met or on a rest day).
    private var challengeBadge: Int {
        let c = Challenge.shared
        guard library.loadedOnce else { return 0 }
        let quota = c.quotaToday(untagged: library.tracks.filter { !Challenge.isTagged($0) }.count)
        return max(quota - c.doneToday, 0)
    }

    var body: some View {
        let playingIn = self.playingIn
        let stale = staleOnKey
        let tree = PlaylistFolder.tree(library.playlists.filter { !library.isEditable($0) })
        List(selection: Binding(get: { library.source }, set: { library.source = $0 ?? .library })) {
            Section {
                Label("Défi", systemImage: "flame")
                    .badge(challengeBadge)
                    .tag(Source.challenge)
            }

            Section("Bibliothèque") {
                Label("Ajouts récents", systemImage: "clock").tag(Source.recent)
                Label(BrowseKind.artists.title, systemImage: BrowseKind.artists.icon)
                    .tag(Source.browse(.artists))
                Label(BrowseKind.albums.title, systemImage: BrowseKind.albums.icon)
                    .tag(Source.browse(.albums))
                Label("Morceaux", systemImage: "music.note")
                    .badge(library.tracks.count)
                    .tag(Source.library)
                Label(BrowseKind.genres.title, systemImage: BrowseKind.genres.icon)
                    .tag(Source.browse(.genres))
                Label(BrowseKind.labels.title, systemImage: BrowseKind.labels.icon)
                    .tag(Source.browse(.labels))
                Label("Hors playlists", systemImage: "tray")
                    .badge(library.unplacedTracks.count)
                    .tag(Source.unplaced)
                Label("Corbeille", systemImage: library.trash.isEmpty ? "trash" : "trash.fill")
                    .badge(library.trash.count)
                    .tag(Source.trash)
            }

            Section {
                ForEach(library.setPlaylists) { p in
                    PlaylistRow(playlist: p, editable: true, isPlaying: playingIn.contains(p.id), onKey: stale[p.id])
                }
                Button {
                    newName = "Nouveau set"
                    showNewSet = true
                } label: {
                    Label("Nouveau set", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            } header: {
                Text("Mes sets")
            } footer: {
                Text("Écrits dans le dossier « \(library.tagsyncFolder) » de Rekordbox.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }

            Section {
                folderContents(tree, playingIn: playingIn, stale: stale)
            } header: {
                HStack(spacing: 6) {
                    Text("Rekordbox")
                    if let key = activeKey {
                        Button {
                            showKeyInfo.toggle()
                        } label: {
                            Image(systemName: "info.circle")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Infos sur la clé \(key.name)")
                        .popover(isPresented: $showKeyInfo, arrowEdge: .trailing) { KeyInfo(key: key) }
                    }
                    Spacer()
                    if let key = usb.keys.first {
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: key.connected ? "externaldrive.fill" : "externaldrive")
                                .foregroundStyle(showKey ? Color.orange : .secondary)
                        }
                        .buttonStyle(.borderless)
                        .padding(.trailing, 10)     // line up with the counts, clear of the scroll bar
                        .help(showKey ? "Ne plus comparer avec la clé \(key.name)"
                              : "Allumer en orange les playlists pas à jour sur la clé \(key.name)"
                                + (key.connected ? "" : " (débranchée : d'après sa copie)"))
                    }
                }
            } footer: {
                if let key = activeKey {
                    Text(keyFooter(key, stale: stale.values.filter(\.stale).count))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .themeBackground(Theme.shared.current.sidebar)
        .listStyle(.sidebar)
        .sheet(item: $folderDiff) { KeyDiffView(items: $0.items) }
        .sheet(isPresented: $showNewSet) {
            NewSetSheet(name: $newName) { name in
                let p = library.createPlaylist(named: name)
                library.source = .playlist(p.id)
            }
        }
    }

    /// Rekordbox playlists that are on the active key (id → the key's version, and whether it differs).
    private var staleOnKey: [String: KeyPlaylist] {
        guard let key = activeKey else { return [:] }
        var out: [String: KeyPlaylist] = [:]
        for p in library.playlists {
            if let kp = usb.onKey(p, in: key) {
                let d = usb.diff(kp, in: key)
                out[p.id] = KeyPlaylist(key: key, playlist: kp, stale: !(d?.isEmpty ?? true),
                                        changes: Set(((d?.toExport ?? []) + (d?.onlyOnKey ?? []) + (d?.renamed.map(\.now) ?? []))
                                            .map { KeyDiff.squash($0.title) + "\u{1F}" + KeyDiff.squash($0.artist) }))
            }
        }
        return out
    }

    private func keyFooter(_ key: USBKey, stale: Int) -> String {
        let onlyOnKey = key.playlists.filter { usb.state(of: $0, in: key) == .notInRekordbox }.count
        var parts = ["En orange : sur la clé \(key.name).",
                     stale == 0 ? "Tout y est à jour." : "🔄 : \(stale) à mettre à jour."]
        if onlyOnKey > 0 { parts.append("\(onlyOnKey) seulement sur la clé (voir ⓘ).") }
        if !key.connected {
            parts.append("Débranchée, vue \(key.lastSeen.formatted(Date.RelativeFormatStyle(presentation: .named).locale(Locale(identifier: "fr_FR")))).")
        }
        return parts.joined(separator: " ")
    }

    /// Folder colours follow its playlists: blue when one holds the track playing, orange when one is
    /// on the key; both → blue with an orange dot on the icon.
    private func folderContents(_ folder: PlaylistFolder, playingIn: Set<String>,
                                stale: [String: KeyPlaylist]) -> AnyView {
        let onKeyIds = Set(stale.keys)
        return AnyView(Group {
            ForEach(folder.folders) { sub in
                DisclosureGroup(isExpanded: expanded(sub.id)) {
                    folderContents(sub, playingIn: playingIn, stale: stale)
                } label: {
                    let playing = sub.contains(playingIn)
                    let onKey = sub.contains(onKeyIds)
                    let color: Color? = playing ? Theme.accent : onKey ? .orange : nil
                    // Playlists inside not up to date on the key: 🔄 (opens one tab per playlist).
                    let changes = sub.allPlaylists.compactMap { stale[$0.id] }.filter(\.stale)
                    HStack {
                        Label {
                            Text(sub.name).foregroundStyle(color ?? .primary)
                        } icon: {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(color ?? .secondary)
                                .overlay(alignment: .topTrailing) {
                                    if playing && onKey { KeyDot().offset(x: 3, y: -2) }
                                }
                        }
                        .fontWeight(color != nil ? .semibold : .regular)
                        Spacer()
                        if !changes.isEmpty {
                            // Distinct tracks: one in several playlists counts once.
                            let count = changes.reduce(into: Set<String>()) { $0.formUnion($1.changes) }.count
                            Button {
                                folderDiff = FolderDiff(items: changes)
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(.borderless)
                            .help("Clique pour voir les écarts. \(changes.count) playlist\(changes.count > 1 ? "s" : "") pas à jour sur la clé, \(count) morceau\(count > 1 ? "x" : "") de différence")
                        }
                        // Distinct tracks in the folder, like the playlists' counts (hidden once open).
                        if !expanded(sub.id).wrappedValue {
                            Text("\(Set(sub.allPlaylists.flatMap(\.trackIds)).count)")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
            ForEach(folder.playlists) { p in
                PlaylistRow(playlist: p, editable: false, isPlaying: playingIn.contains(p.id), onKey: stale[p.id])
            }
        })
    }

    private func expanded(_ path: String) -> Binding<Bool> {
        Binding(
            get: { expandedStore.split(separator: "\n").contains { $0 == path } },
            set: { open in
                var set = Set(expandedStore.split(separator: "\n").map(String.init))
                if open { set.insert(path) } else { set.remove(path) }
                expandedStore = set.sorted().joined(separator: "\n")
            })
    }
}

struct PlaylistRow: View {
    let playlist: Playlist
    let editable: Bool
    let isPlaying: Bool
    /// The key's version, when this playlist is on the key (key mode on).
    var onKey: KeyPlaylist? = nil
    var library = Library.shared
    var usb = USBKeys.shared
    @State private var renaming = false
    @State private var showDiff = false
    @State private var newName = ""

    var body: some View {
        let p = playlist
        // Blue (track playing) wins; on the key as well → an orange dot on the icon.
        let color: Color? = isPlaying ? Theme.accent : onKey != nil ? .orange : nil
        HStack {
            Label {
                Text(p.name).foregroundStyle(color ?? .primary)
            } icon: {
                Image(systemName: editable ? "music.note.list" : "list.bullet")
                    .foregroundStyle(color ?? .secondary)
                    .overlay(alignment: .topTrailing) {
                        if isPlaying && onKey != nil { KeyDot().offset(x: 3, y: -2) }
                    }
            }
            .fontWeight(color != nil ? .semibold : .regular)
            Spacer()
            keyBadge
            if p.pending {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(.orange)
                    .help("Sera écrit dans Rekordbox à sa fermeture")
            }
            Text("\(p.trackIds.count)").foregroundStyle(.secondary).monospacedDigit()
        }
        .help(isPlaying ? "Contient le morceau en lecture" : "")
        .tag(Source.playlist(p.id))
        .sheet(isPresented: $showDiff) {
            if let onKey { KeyDiffView(items: [onKey]) }
        }
        .dropDestination(for: String.self) { items, _ in
            let ids = items.flatMap { $0.split(separator: "\n").map(String.init) }
            if editable {
                library.add(ids, to: p.id)
            } else {
                // Dropping on a Rekordbox playlist: make an editable copy with the tracks added.
                let copy = library.duplicate(p)
                library.add(ids, to: copy.id)
                library.source = .playlist(copy.id)
            }
            return true
        }
        .sheet(isPresented: $renaming) {
            NewSetSheet(name: $newName, title: "Renommer le set", action: "Renommer") { library.rename(p, to: $0) }
                .onAppear { newName = p.name }
        }
        .contextMenu {
            if editable {
                Button("Renommer…") { renaming = true }
                Button("Dupliquer") { library.source = .playlist(library.duplicate(p).id) }
                Divider()
                Button("Supprimer le set", role: .destructive) { library.delete(p) }
            } else {
                Button("Copier dans Mes sets") { library.source = .playlist(library.duplicate(p).id) }
            }
        }
    }
}

extension PlaylistRow {
    /// Not up to date on the key: 🔄 opens the list of tracks that differ.
    @ViewBuilder var keyBadge: some View {
        if let onKey, onKey.stale {
            Button {
                showDiff = true
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("Pas à jour sur la clé \(onKey.key.name) : clique pour voir les morceaux")
        }
    }
}

/// The playlists a folder's 🔄 opens.
struct FolderDiff: Identifiable {
    let id = UUID()
    let items: [KeyPlaylist]
}

/// A playlist as it is on a key.
struct KeyPlaylist {
    let key: USBKey
    let playlist: Playlist
    /// Not the same tracks as in Rekordbox.
    let stale: Bool
    /// Tracks to export + tracks only on the key (title + artist, squashed).
    var changes: Set<String> = []
}

/// Orange dot on a blue (playing) folder or playlist: it is on the key too.
struct KeyDot: View {
    var body: some View {
        Circle()
            .fill(.orange)
            .frame(width: 6, height: 6)
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
    }
}

/// The tracks that differ between a key's playlist and Rekordbox's, and what to do about it.
struct KeyDiffView: View {
    /// As they were when the window opened (one tab each); the window follows the key's latest read.
    let items: [KeyPlaylist]
    var usb = USBKeys.shared
    var theme = Theme.shared
    @Environment(\.dismiss) private var dismiss
    @State private var rereading = false
    @State private var rereadAt: Date?
    @State private var tab = 0

    init(items: [KeyPlaylist]) { self.items = items }
    init(playlist: Playlist, key: USBKey) { items = [KeyPlaylist(key: key, playlist: playlist, stale: true)] }

    private var current: KeyPlaylist { items[min(tab, items.count - 1)] }
    private func live(_ item: KeyPlaylist) -> (USBKey, Playlist) {
        let key = usb.keys.first { $0.name == item.key.name } ?? item.key
        let p = key.playlists.first { $0.folderPath == item.playlist.folderPath && $0.name == item.playlist.name }
        return (key, p ?? item.playlist)
    }

    /// "Just In Case › Tech House"
    private func path(_ item: KeyPlaylist) -> String {
        let folder = item.key.rekordboxPath(item.playlist)
        let parts = folder.isEmpty ? [] : folder.split(separator: "/").map(String.init)
        return (parts + [item.playlist.name]).joined(separator: " › ")
    }

    var body: some View {
        let (key, playlist) = live(current)
        VStack(spacing: 0) {
            ZStack {
                Text(items.count == 1 ? "\(path(current)) · clé \(key.name) / Rekordbox"
                     : "\(items.count) playlists à mettre à jour · clé \(key.name) / Rekordbox")
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 80)
                HStack {
                    TrafficLights { dismiss() }
                    Spacer()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            Divider()
            if items.count > 1 { tabBar }
            if let d = usb.diff(playlist, in: key) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        summary(key: key, playlist: playlist, diff: d)
                        group("À exporter sur la clé", "Dans la playlist Rekordbox, pas encore sur la clé",
                              icon: "plus.circle.fill", color: .green, d.toExport)
                        group("Seulement sur la clé", "Retirés de la playlist dans Rekordbox depuis l'export",
                              icon: "minus.circle.fill", color: .red, d.onlyOnKey)
                        if !d.renamed.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Infos périmées sur la clé (\(d.renamed.count))", systemImage: "pencil.circle.fill")
                                    .font(.headline).foregroundStyle(.orange)
                                Text("Titre ou artiste changé dans Rekordbox depuis l'export : la XDJ affiche encore l'ancien. La synchro de Rekordbox ne réécrit pas les morceaux déjà sur la clé : retire puis réexporte la playlist.")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                ForEach(d.renamed.indices, id: \.self) { i in
                                    let o = d.renamed[i].old, n = d.renamed[i].now
                                    HStack(spacing: 6) {
                                        Text(o.artist == n.artist ? o.title : "\(o.artist) — \(o.title)")
                                            .foregroundStyle(.secondary)
                                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                                        Text(o.artist == n.artist ? n.title : "\(n.artist) — \(n.title)")
                                    }
                                    .lineLimit(1)
                                }
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if d.isEmpty {
                            Label("À jour : mêmes morceaux des deux côtés.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Text("Pour aligner la clé : exporte cette playlist depuis Rekordbox, puis relis la clé.")
                        }
                        if let rereadAt {
                            Text("Clé relue à \(rereadAt.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(Locale(identifier: "fr_FR")))).")
                                .foregroundStyle(.secondary)
                        }
                        if !key.connected {
                            Text("Clé débranchée : comparaison avec sa copie du \(key.lastSeen.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "fr_FR")))).")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    Spacer()
                    if key.connected {
                        Button {
                            reread()
                        } label: {
                            if rereading {
                                ProgressView().controlSize(.small).frame(width: 80)
                            } else {
                                Label("Relire la clé", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(rereading)
                        .help("Relit la clé maintenant, par exemple après un export depuis Rekordbox")
                    }
                    Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
                }
                .padding(14)
            }
        }
        .frame(width: 720, height: 520)
        .background(WindowTint(color: theme.current.content, scheme: theme.current.colorScheme))
        .preferredColorScheme(theme.current.colorScheme)
        .tint(theme.current.accent)
    }

    /// One tab per playlist, with its full path; ✓ once it is up to date.
    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { i in
                    let (k, p) = live(items[i])
                    let done = usb.diff(p, in: k)?.isEmpty ?? false
                    Button {
                        tab = i
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: done ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                                .foregroundStyle(done ? .green : .orange)
                            Text(path(items[i])).lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(i == tab ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fontWeight(i == tab ? .semibold : .regular)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Counts on both sides, what TagSync read, and why Rekordbox may show something else.
    private func summary(key: USBKey, playlist: Playlist, diff: KeyDiff) -> some View {
        let fr = Locale(identifier: "fr_FR")
        let rb = usb.rekordboxPlaylist(for: playlist, in: key)
        let onKey = playlist.trackIds.count + (key.unmatched[playlist.id]?.count ?? 0)
        return VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                GridRow {
                    Text("Sur la clé").foregroundStyle(.secondary)
                    Text("\(onKey) morceau\(onKey > 1 ? "x" : "")").monospacedDigit()
                }
                GridRow {
                    Text("Dans Rekordbox").foregroundStyle(.secondary)
                    Text("\(rb?.trackIds.count ?? 0) morceau\((rb?.trackIds.count ?? 0) > 1 ? "x" : "")").monospacedDigit()
                }
                GridRow {
                    Text("Dossier").foregroundStyle(.secondary)
                    Text(key.rekordboxPath(playlist).isEmpty ? "—" : key.rekordboxPath(playlist).replacingOccurrences(of: "/", with: " › "))
                }
                GridRow {
                    Text("Export lu").foregroundStyle(.secondary)
                    Text(key.readAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(fr)))
                }
            }
            .font(.callout)
            Text("TagSync lit la base « export.pdb » de la clé : celle que lisent les XDJ et les CDJ jusqu'au CDJ-3000.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func reread() {
        rereading = true
        usb.rescan(force: true)
        Task {
            try? await Task.sleep(for: .seconds(1.2))   // the read runs in the background (~0.3 s)
            rereading = false
            rereadAt = .now
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ help: String, icon: String, color: Color, _ items: [KeyDiff.Item]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("\(title) (\(items.count))", systemImage: icon)
                    .font(.headline)
                    .foregroundStyle(color)
                    .help(help)
                ForEach(items.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Text(items[i].title).lineLimit(1)
                        Text(items[i].artist).foregroundStyle(.secondary).lineLimit(1)
                        if items[i].fileOnKey {
                            Text("fichier déjà sur la clé, absent de cette playlist")
                                .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}

/// What TagSync knows about a key: plugged in or not, last seen, export date, size.
struct KeyInfo: View {
    let key: USBKey
    var usb = USBKeys.shared

    var body: some View {
        let outdated = key.playlists.filter { usb.state(of: $0, in: key) == .different }.count
        VStack(alignment: .leading, spacing: 10) {
            Label("Clé \(key.name)", systemImage: key.connected ? "externaldrive.fill" : "externaldrive")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                row("État", key.connected ? "Branchée" : "Débranchée")
                if !key.connected {
                    row("Dernier branchement", key.lastSeen.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "fr_FR"))))
                }
                row("Dernier export", key.readAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "fr_FR"))))
                row("Playlists", "\(key.playlists.count)")
                row("Morceaux", "\(key.trackCount)")
                row("Pas à jour", outdated == 0 ? "aucune" : "\(outdated) playlist\(outdated > 1 ? "s" : "")")
            }
            .font(.callout)
            let onlyOnKey = key.playlists.filter { usb.state(of: $0, in: key) == .notInRekordbox }
            if !onlyOnKey.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Seulement sur la clé").font(.caption.weight(.semibold))
                    ForEach(onlyOnKey) { p in
                        Text(key.rekordboxPath(p).isEmpty ? p.name : "\(key.rekordboxPath(p)) › \(p.name)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Lecture seule : c'est Rekordbox qui écrit sur la clé.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Ignorer cette clé") { usb.ignore(key) }
                    .help("Pour une clé de secours, par exemple : TagSync ne la lira plus, même branchée")
                if !key.connected {
                    Button("Oublier cette clé", role: .destructive) { usb.forget(key) }
                        .help("Supprime la copie gardée ; elle reviendra au prochain branchement")
                }
            }
            .buttonStyle(.link)
            .font(.caption)
            Text("Clés suivies ou ignorées : Réglages › Clés USB.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 280, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}

struct NewSetSheet: View {
    @Binding var name: String
    var title = "Nouveau set"
    var action = "Créer"
    var onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TextField("Nom", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit(create)
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                Button(action, action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        onCreate(n)
        dismiss()
    }
}
