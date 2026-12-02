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
                    PlaylistRow(playlist: p, editable: true, isPlaying: playingIn.contains(p.id))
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

            Section("Rekordbox") {
                folderContents(tree, playingIn: playingIn)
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

    private func folderContents(_ folder: PlaylistFolder, playingIn: Set<String>) -> AnyView {
        AnyView(Group {
            ForEach(folder.folders) { sub in
                DisclosureGroup(isExpanded: expanded(sub.id)) {
                    folderContents(sub, playingIn: playingIn)
                } label: {
                    let hot = sub.contains(playingIn)
                    Label {
                        Text(sub.name)
                    } icon: {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(hot ? Theme.accent : .secondary)
                    }
                    .fontWeight(hot ? .semibold : .regular)
                }
            }
            ForEach(folder.playlists) { p in
                PlaylistRow(playlist: p, editable: false, isPlaying: playingIn.contains(p.id))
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
    var library = Library.shared
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let p = playlist
        HStack {
            Label {
                Text(p.name)
            } icon: {
                Image(systemName: editable ? "music.note.list" : "list.bullet")
                    .foregroundStyle(isPlaying ? Theme.accent : .secondary)
            }
            .fontWeight(isPlaying ? .semibold : .regular)
            .foregroundStyle(isPlaying ? Theme.accent : .primary)
            Spacer()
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
