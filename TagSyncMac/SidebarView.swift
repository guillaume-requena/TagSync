import SwiftUI

/// A Rekordbox playlist folder ("Selecta/Brunch" → Selecta › Brunch).
struct PlaylistFolder: Identifiable {
    let id: String          // full path
    let name: String
    var folders: [PlaylistFolder] = []
    var playlists: [Playlist] = []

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

    var body: some View {
        let playingIn = self.playingIn
        let stale = staleOnKey
        let tree = PlaylistFolder.tree(library.playlists.filter { !library.isEditable($0) })
        List(selection: Binding(get: { library.source }, set: { library.source = $0 ?? .library })) {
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
                        .help(showKey ? "Ne plus comparer avec la clé \(key.name)"
                              : "Allumer en orange les playlists pas à jour sur la clé \(key.name)"
                                + (key.connected ? "" : " (débranchée : d'après sa copie)"))
                    }
                }
            } footer: {
                if let key = activeKey {
                    Text(keyFooter(key, stale: stale.count))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .themeBackground(Theme.shared.current.sidebar)
        .listStyle(.sidebar)
        .sheet(isPresented: $showNewSet) {
            NewSetSheet(name: $newName) { name in
                let p = library.createPlaylist(named: name)
                library.source = .playlist(p.id)
            }
        }
    }

    /// Rekordbox playlists whose copy on the active key differs (id → the key's version).
    private var staleOnKey: [String: KeyPlaylist] {
        guard let key = activeKey else { return [:] }
        var out: [String: KeyPlaylist] = [:]
        for p in library.playlists {
            if let kp = usb.onKey(p, in: key), usb.state(of: kp, in: key) == .different {
                out[p.id] = KeyPlaylist(key: key, playlist: kp)
            }
        }
        return out
    }

    private func keyFooter(_ key: USBKey, stale: Int) -> String {
        let onlyOnKey = key.playlists.filter { usb.state(of: $0, in: key) == .notInRekordbox }.count
        var parts = [stale == 0 ? "Tout est à jour sur la clé \(key.name)."
                     : "En orange : pas à jour sur la clé \(key.name) (\(stale))."]
        if onlyOnKey > 0 { parts.append("\(onlyOnKey) seulement sur la clé (voir ⓘ).") }
        if !key.connected {
            parts.append("Débranchée, vue \(key.lastSeen.formatted(Date.RelativeFormatStyle(presentation: .named).locale(Locale(identifier: "fr_FR")))).")
        }
        return parts.joined(separator: " ")
    }

    /// Folder colours follow its playlists: blue when one holds the track playing, orange when one
    /// isn't up to date on the key; both → blue folder with an orange dot.
    private func folderContents(_ folder: PlaylistFolder, playingIn: Set<String>,
                                stale: [String: KeyPlaylist]) -> AnyView {
        let staleIds = Set(stale.keys)
        return AnyView(Group {
            ForEach(folder.folders) { sub in
                DisclosureGroup(isExpanded: expanded(sub.id)) {
                    folderContents(sub, playingIn: playingIn, stale: stale)
                } label: {
                    let playing = sub.contains(playingIn)
                    let outdated = sub.contains(staleIds)
                    let color: Color? = playing ? Theme.accent : outdated ? .orange : nil
                    Label {
                        Text(sub.name)
                    } icon: {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(color ?? .secondary)
                            .overlay(alignment: .topTrailing) {
                                if playing && outdated { StaleDot().offset(x: 3, y: -2) }
                            }
                    }
                    .fontWeight(color != nil ? .semibold : .regular)
                    .help(playing && outdated ? "Contient le morceau en lecture, et des playlists pas à jour sur la clé"
                          : outdated ? "Contient des playlists pas à jour sur la clé" : "")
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
    /// The key's version, when this playlist isn't up to date on the key (key mode on).
    var onKey: KeyPlaylist? = nil
    var library = Library.shared
    var usb = USBKeys.shared
    @State private var renaming = false
    @State private var showDiff = false
    @State private var newName = ""

    var body: some View {
        let p = playlist
        // Blue (track playing) wins the name; orange (not up to date on the key) stays on the 🔄 button.
        let color: Color? = isPlaying ? Theme.accent : onKey != nil ? .orange : nil
        HStack {
            Label {
                Text(p.name)
            } icon: {
                Image(systemName: editable ? "music.note.list" : "list.bullet")
                    .foregroundStyle(color ?? .secondary)
            }
            .fontWeight(color != nil ? .semibold : .regular)
            .foregroundStyle(color ?? .primary)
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
        if let onKey {
            Button {
                showDiff = true
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("Pas à jour sur la clé \(onKey.key.name) : clique pour voir les morceaux")
            .sheet(isPresented: $showDiff) {
                KeyDiffView(playlist: onKey.playlist, key: onKey.key)
            }
        }
    }
}

/// A playlist as it is on a key.
struct KeyPlaylist {
    let key: USBKey
    let playlist: Playlist
}

/// Orange dot on a blue folder: it also holds playlists not up to date on the key.
struct StaleDot: View {
    var body: some View {
        Circle()
            .fill(.orange)
            .frame(width: 6, height: 6)
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
    }
}

/// The tracks that differ between a key's playlist and Rekordbox's, and what to do about it.
struct KeyDiffView: View {
    let playlist: Playlist
    let key: USBKey
    var usb = USBKeys.shared
    var theme = Theme.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("\(playlist.name) · clé \(key.name) / Rekordbox").font(.headline)
                HStack {
                    TrafficLights { dismiss() }
                    Spacer()
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            Divider()
            if let d = usb.diff(playlist, in: key) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        group("À exporter sur la clé", "Dans la playlist Rekordbox, pas encore sur la clé",
                              icon: "plus.circle.fill", color: .green, d.toExport)
                        group("Seulement sur la clé", "Retirés de la playlist dans Rekordbox depuis l'export",
                              icon: "minus.circle.fill", color: .red, d.onlyOnKey)
                        if !d.renamed.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Renommés depuis l'export (\(d.renamed.count))", systemImage: "pencil.circle.fill")
                                    .font(.headline).foregroundStyle(.secondary)
                                Text("Mêmes morceaux, nouveau titre : ça ne compte pas comme une différence.")
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(d.renamed.indices, id: \.self) { i in
                                    Text("\(d.renamed[i].old.title)  →  \(d.renamed[i].now.title)")
                                        .foregroundStyle(.secondary).lineLimit(1)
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
                        Text(d.isEmpty ? "Mêmes morceaux des deux côtés."
                             : "Pour aligner la clé : exporte cette playlist sur la clé depuis Rekordbox.")
                        if !key.connected {
                            Text("Clé débranchée : comparaison avec sa copie du \(key.lastSeen.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "fr_FR")))).")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    Spacer()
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
            if !key.connected {
                Button("Oublier cette clé", role: .destructive) { usb.forget(key) }
                    .buttonStyle(.link)
                    .font(.caption)
            }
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
