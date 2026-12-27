import SwiftUI

// MARK: – Root (tab view)

struct PlaylistsView: View {
    @ObservedObject private var store  = PlaylistStore.shared
    @ObservedObject private var player = PlayerController.shared

    @State private var showNewPlaylistSheet = false
    @State private var showNewFolderSheet   = false

    var body: some View {
        NavigationView {
            Group {
                if store.playlists.isEmpty && store.allFolderPaths.isEmpty && store.deletedRekordboxPlaylists.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(store.treeNodes) { node in
                            PlaylistTreeNodeView(node: node)
                        }
                        if !store.deletedRekordboxPlaylists.isEmpty {
                            Section {
                                ForEach(store.deletedTreeNodes) { node in
                                    DeletedTreeNodeView(node: node)
                                }
                            } header: {
                                Text("Recently Deleted")
                            }
                        }
                    }
                    .listStyle(.plain)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if player.isActive || ChallengeStore.shared.runsInBackground { MiniPlayerView() }
                    }
                }
            }
            .navigationTitle("Playlists")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    LibraryWarningButton()
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showNewPlaylistSheet = true } label: {
                            Label("New Playlist", systemImage: "music.note.list")
                        }
                        Button { showNewFolderSheet = true } label: {
                            Label("New Folder", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showNewPlaylistSheet) { NewPlaylistSheet() }
            .sheet(isPresented: $showNewFolderSheet)   { NewFolderSheet() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "music.note.list")
                .font(.system(size: 56))
                .foregroundColor(.accentColor.opacity(0.5))
            Text("No Playlists Yet")
                .font(.title2.bold())
            Text("Import from Rekordbox or swipe left\non any track to add it to a playlist.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            Button { showNewPlaylistSheet = true } label: {
                Label("New Playlist", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }
}

// MARK: – Recursive tree node view

struct PlaylistTreeNodeView: View {
    let node: PlaylistTreeNode
    @State private var isExpanded = false

    var body: some View {
        switch node {
        case .folder(let fid, let name, let children):
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(children) { child in
                    PlaylistTreeNodeView(node: child)
                }
            } label: {
                FolderRowView(name: name, children: children)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    PlaylistStore.shared.removeFolder(path: fid)
                } label: {
                    Label("Delete", systemImage: "trash").labelStyle(.iconOnly)
                }
            }

        case .playlist(let playlist):
            NavigationLink(destination: PlaylistDetailView(playlistID: playlist.id)) {
                PlaylistRowView(playlist: playlist)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    PlaylistStore.shared.removePlaylist(id: playlist.id)
                } label: {
                    Label("Delete", systemImage: "trash").labelStyle(.iconOnly)
                }
            }
        }
    }
}

// MARK: – Folder row

struct FolderRowView: View {
    let name: String
    let children: [PlaylistTreeNode]
    @ObservedObject private var player = PlayerController.shared

    private var totalTracks: Int { collectTrackIDs(children).count }
    private var containsNowPlaying: Bool {
        guard player.isActive else { return false }
        return nodeContains(children, trackID: player.nowPlayingTrackID)
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(containsNowPlaying ? Color.accentColor : Color.secondary.opacity(0.12))
                Image(systemName: "folder.fill")
                    .foregroundColor(containsNowPlaying ? .white : .secondary.opacity(0.7))
                    .font(.body)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body)
                    .foregroundColor(.primary)
                Text("\(totalTracks) track\(totalTracks == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }

    private func nodeContains(_ nodes: [PlaylistTreeNode], trackID: String) -> Bool {
        nodes.contains { node in
            switch node {
            case .folder(_, _, let ch): return nodeContains(ch, trackID: trackID)
            case .playlist(let p):      return p.trackIDs.contains(trackID)
            }
        }
    }

    private func collectTrackIDs(_ nodes: [PlaylistTreeNode]) -> Set<String> {
        let lib = MusicLibrary.shared
        return nodes.reduce(into: Set<String>()) { set, node in
            switch node {
            case .folder(_, _, let ch): set.formUnion(collectTrackIDs(ch))
            case .playlist(let p):
                set.formUnion(p.trackIDs.filter { lib.tracksById[$0] != nil })
            }
        }
    }
}

// MARK: – Playlist row

struct PlaylistRowView: View {
    let playlist: Playlist
    @ObservedObject private var store  = PlaylistStore.shared
    @ObservedObject private var player = PlayerController.shared

    private var containsNowPlaying: Bool {
        player.isActive && playlist.trackIDs.contains(player.nowPlayingTrackID)
    }

    var body: some View {
        let resolvedCount = store.tracks(in: playlist).count
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(containsNowPlaying ? Color.accentColor : iconColor.opacity(0.15))
                Image(systemName: playlist.isFromRekordbox ? "music.note.list" : "plus.square.on.square")
                    .foregroundColor(containsNowPlaying ? .white : iconColor.opacity(0.7))
                    .font(.body)
            }
            .frame(width: 36, height: 36)
            .animation(.easeInOut(duration: 0.2), value: containsNowPlaying)

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.body)
                    .foregroundColor(playlist.isFromRekordbox ? .primary : .green)
                Text("\(resolvedCount) track\(resolvedCount == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if !playlist.isFromRekordbox {
                Image(systemName: "iphone")
                    .font(.caption2)
                    .foregroundColor(.green.opacity(0.8))
            }
        }
        .padding(.vertical, 2)
    }

    private var iconColor: Color {
        playlist.isFromRekordbox ? .secondary : .green
    }
}

// MARK: – Deleted tree node

private struct DeletedTreeNodeView: View {
    let node: PlaylistTreeNode
    @State private var isExpanded = true

    var body: some View {
        switch node {
        case .folder(let fid, let name, let children):
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(children) { child in
                    DeletedTreeNodeView(node: child)
                }
            } label: {
                Label(name, systemImage: "folder.fill")
                    .foregroundColor(.secondary)
                    .font(.subheadline)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button {
                    PlaylistStore.shared.restoreDeletedFolder(path: fid)
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                }
                .tint(.green)
            }

        case .playlist(let playlist):
            DeletedPlaylistRow(playlist: playlist)
        }
    }
}

// MARK: – Deleted playlist row

struct DeletedPlaylistRow: View {
    let playlist: Playlist

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.08))
                Image(systemName: "trash")
                    .foregroundColor(.secondary.opacity(0.5))
                    .font(.body)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.body)
                    .foregroundColor(.secondary)
                Text("\(playlist.trackIDs.count) track\(playlist.trackIDs.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.7))
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                PlaylistStore.shared.restoreDeletedPlaylist(id: playlist.id)
            } label: {
                Label("Restore", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
            }
            .tint(.green)
        }
    }
}

// MARK: – New playlist sheet (name + optional folder)

struct NewPlaylistSheet: View {
    @ObservedObject private var store = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name       = ""
    @State private var folderPath = ""

    var body: some View {
        NavigationView {
            Form {
                Section("Name") {
                    TextField("Playlist name", text: $name)
                }

                Section {
                    Picker("Folder", selection: $folderPath) {
                        Text("None (root level)").tag("")
                        ForEach(store.allFolderPaths, id: \.self) { path in
                            Text(path.components(separatedBy: "/").joined(separator: " › "))
                                .tag(path)
                        }
                    }
                } header: {
                    Text("Location")
                } footer: {
                    if !folderPath.isEmpty {
                        Text("Will appear inside: \(folderPath.components(separatedBy: "/").joined(separator: " › "))")
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("New Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Create") {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        if !n.isEmpty { store.createPlaylist(name: n, folderPath: folderPath) }
                        dismiss()
                    }
                    .bold()
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: – New folder sheet

struct NewFolderSheet: View {
    @ObservedObject private var store = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name       = ""
    @State private var parentPath = ""

    private var fullPath: String {
        parentPath.isEmpty ? name : "\(parentPath)/\(name)"
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Name") {
                    TextField("Folder name", text: $name)
                }

                Section {
                    Picker("Inside", selection: $parentPath) {
                        Text("Root level").tag("")
                        ForEach(store.allFolderPaths, id: \.self) { path in
                            Text(path.components(separatedBy: "/").joined(separator: " › "))
                                .tag(path)
                        }
                    }
                } header: {
                    Text("Location")
                } footer: {
                    if !name.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("Path: \(fullPath.components(separatedBy: "/").joined(separator: " › "))")
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("New Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Create") {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        if !n.isEmpty {
                            let path = parentPath.isEmpty ? n : "\(parentPath)/\(n)"
                            store.createFolder(path: path)
                        }
                        dismiss()
                    }
                    .bold()
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: – Playlist detail

struct PlaylistDetailView: View {
    let playlistID: String
    @ObservedObject private var store   = PlaylistStore.shared
    @ObservedObject private var library = MusicLibrary.shared

    private var playlist: Playlist? { store.playlists.first { $0.id == playlistID } }

    var body: some View {
        if let pl = playlist {
            PlaylistDetailContent(playlist: pl)
        } else {
            Text("Playlist not found")
                .foregroundColor(.secondary)
                .navigationTitle("Playlist")
        }
    }
}

struct PlaylistDetailContent: View {
    let playlist: Playlist
    @ObservedObject private var store    = PlaylistStore.shared
    @ObservedObject private var library  = MusicLibrary.shared
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var player   = PlayerController.shared

    // ── Filter / sort state (mirrors TrackListContent) ──
    @State private var tagFilter: TagFilterMode     = .all
    @State private var filterKeyCompat              = false
    @State private var filterGenres: Set<String>    = []
    @State private var sortOrder: TrackSortOrder    = .bpm
    @State private var searchText                   = ""
    @State private var cachedFiltered: [Track]      = []
    @State private var tagSheetTrack: Track?        = nil

    private var allTracks: [Track]   { store.tracks(in: playlist) }
    private var removedTracks: [Track] {
        playlist.rekordboxTrackIDs
            .filter { !playlist.trackIDs.contains($0) }
            .compactMap { id in library.tracksById[id] }
    }

    private var availableGenres: [String] {
        Array(Set(allTracks.compactMap { $0.genre }.filter { !$0.isEmpty })).sorted()
    }
    private var nowPlayingCamelotKey: CamelotKey? {
        guard !player.nowPlayingTrackID.isEmpty else { return nil }
        return CamelotKey(tagStore.tags(for: player.nowPlayingTrackID).key)
    }
    private func keyCompatibility(for track: Track) -> CamelotKey.Compatibility {
        guard let pk = nowPlayingCamelotKey,
              let tk = CamelotKey(tagStore.tags(for: track.id).key) else { return .none }
        let c = pk.compatibility(with: tk)
        return (c == .perfect || c == .compatible) ? c : .none
    }

    @ViewBuilder
    private func currentTrackRow(_ track: Track) -> some View {
        TrackRowView(
            track: track,
            queue: cachedFiltered,
            tags: tagStore.tags(for: track.id),
            isCurrentTrack: player.isActive && player.nowPlayingTrackID == track.id,
            isPlaying: player.isPlaying,
            keyCompatibility: keyCompatibility(for: track),
            onTagTap: { tagSheetTrack = track }
        )
        .overlay(alignment: .leading) {
            if !playlist.rekordboxTrackIDs.contains(track.id) {
                Circle().fill(Color.green).frame(width: 5, height: 5).offset(x: -6)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                PlayerController.shared.addToUpNext(track)
            } label: {
                Label("Next Up", systemImage: "text.line.first.and.arrowtriangle.forward").labelStyle(.iconOnly)
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                store.removeTrack(track.id, from: playlist.id)
            } label: {
                Label("Remove", systemImage: "minus.circle").labelStyle(.iconOnly)
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
    }

    var body: some View {
        List {
            // ── Filtered current tracks ─────────────────────────────────
            if !cachedFiltered.isEmpty {
                Section {
                    ForEach(cachedFiltered) { track in
                        currentTrackRow(track)
                    }
                } header: {
                    Text("\(cachedFiltered.count) / \(allTracks.count) track\(allTracks.count == 1 ? "" : "s")")
                }
            }

            // ── Removed from Rekordbox version ──────────────────────────
            if !removedTracks.isEmpty {
                Section {
                    ForEach(removedTracks) { track in
                        TrackRowView(
                            track: track,
                            queue: removedTracks,
                            tags: tagStore.tags(for: track.id),
                            isCurrentTrack: player.isActive && player.nowPlayingTrackID == track.id,
                            isPlaying: player.isPlaying,
                            onTagTap: { tagSheetTrack = track }
                        )
                        .opacity(0.45)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button { store.addTrack(track.id, to: playlist.id) } label: {
                                Label("Restore", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                            }.tint(.green)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                    }
                } header: {
                    Text("Removed from Rekordbox version").foregroundColor(.red.opacity(0.7))
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $searchText, prompt: "Title or artist")
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                TagFilterButton(tagFilter: $tagFilter, onChanged: recompute)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 14) {
                    // Key filter
                    if player.isActive, let key = nowPlayingCamelotKey {
                        Button { filterKeyCompat.toggle(); recompute() } label: {
                            Text(key.display)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(filterKeyCompat ? Color.green : Color(.systemGray5))
                                .foregroundColor(filterKeyCompat ? .black : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    // Genre filter
                    if !availableGenres.isEmpty {
                        GenreFilterButton(genres: availableGenres, selected: $filterGenres, onChanged: recompute)
                    }
                    // Sort
                    Menu {
                        Picker("Sort by", selection: $sortOrder) {
                            ForEach(TrackSortOrder.allCases) { order in
                                Label(order.rawValue, systemImage: sortIcon(for: order)).tag(order)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if player.isActive || ChallengeStore.shared.runsInBackground { MiniPlayerView() }
        }
        .sheet(item: $tagSheetTrack) { track in NavigationView { TrackTagView(track: track) } }
        .onAppear { recompute() }
        .onChange(of: searchText)     { _ in recompute() }
        .onChange(of: sortOrder)      { _ in recompute() }
        .onChange(of: allTracks.count){ _ in recompute() }
        .onChange(of: player.isActive) { active in
            if !active && filterKeyCompat { filterKeyCompat = false; recompute() }
        }
    }

    private func recompute() {
        var result = allTracks
        switch tagFilter {
        case .all:      break
        case .tagged:   result = result.filter { !tagStore.tags(for: $0.id).isEmpty }
        case .untagged: result = result.filter {  tagStore.tags(for: $0.id).isEmpty }
        }
        if filterKeyCompat, let pk = nowPlayingCamelotKey {
            result = result.filter {
                guard let k = CamelotKey(tagStore.tags(for: $0.id).key) else { return false }
                let c = pk.compatibility(with: k)
                return c == .perfect || c == .compatible
            }
        }
        if !filterGenres.isEmpty {
            result = result.filter { filterGenres.contains($0.genre) }
        }
        if !searchText.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(searchText) ||
                $0.artist.localizedCaseInsensitiveContains(searchText)
            }
        }
        switch sortOrder {
        case .title:  result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist: result.sort { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .bpm:
            result.sort {
                let b0 = $0.bpm > 0 ? $0.bpm : tagStore.tags(for: $0.id).bpm
                let b1 = $1.bpm > 0 ? $1.bpm : tagStore.tags(for: $1.id).bpm
                guard b0 > 0 else { return false }
                guard b1 > 0 else { return true }
                return b0 < b1
            }
        case .rating:
            result.sort {
                let r0 = tagStore.tags(for: $0.id).rating > 0 ? tagStore.tags(for: $0.id).rating : $0.libraryRating
                let r1 = tagStore.tags(for: $1.id).rating > 0 ? tagStore.tags(for: $1.id).rating : $1.libraryRating
                return r0 > r1
            }
        }
        cachedFiltered = result
    }

    private func sortIcon(for order: TrackSortOrder) -> String {
        switch order {
        case .title: return "textformat"
        case .artist: return "person"
        case .bpm: return "metronome"
        case .rating: return "star"
        }
    }
}
