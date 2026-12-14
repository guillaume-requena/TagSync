import SwiftUI

/// Sheet presented when the user swipes to "Add to Playlist" on a track row.
/// Shows playlists in a collapsible folder tree (folders start expanded).
/// Only playlist rows are tappable — folders are navigation only.
struct PlaylistSelectorSheet: View {
    let trackID: String
    @ObservedObject private var store = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showNewPlaylistSheet = false
    @State private var showNewFolderSheet   = false

    var body: some View {
        NavigationView {
            List {
                // ── Create new playlist ────────────────────────────────────
                Section {
                    Button {
                        showNewPlaylistSheet = true
                    } label: {
                        Label("New Playlist…", systemImage: "plus.circle.fill")
                            .foregroundColor(.accentColor)
                    }
                }

                // ── Tree view ──────────────────────────────────────────────
                if !store.treeNodes.isEmpty {
                    Section {
                        ForEach(store.treeNodes) { node in
                            PlaylistSelectorNodeView(node: node, trackID: trackID)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showNewFolderSheet = true } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showNewPlaylistSheet) {
                QuickNewPlaylistSheet(trackID: trackID)
            }
            .sheet(isPresented: $showNewFolderSheet) {
                NewFolderSheet()
            }
        }
    }
}

// MARK: – Recursive tree node

private struct PlaylistSelectorNodeView: View {
    let node: PlaylistTreeNode
    let trackID: String
    @State private var isExpanded = false

    var body: some View {
        switch node {
        case .folder(_, let name, let children):
            let hasTrack = subtreeContains(children, trackID: trackID)
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(children) { child in
                    PlaylistSelectorNodeView(node: child, trackID: trackID)
                }
            } label: {
                Label(name, systemImage: "folder.fill")
                    .foregroundColor(hasTrack ? .accentColor : .secondary)
                    .font(.subheadline)
            }

        case .playlist(let playlist):
            PlaylistSelectorRow(playlist: playlist, trackID: trackID)
        }
    }

    private func subtreeContains(_ nodes: [PlaylistTreeNode], trackID: String) -> Bool {
        nodes.contains { node in
            switch node {
            case .folder(_, _, let ch): return subtreeContains(ch, trackID: trackID)
            case .playlist(let p):      return p.trackIDs.contains(trackID)
            }
        }
    }
}

// MARK: – Playlist row (tappable, shows checkmark)

private struct PlaylistSelectorRow: View {
    let playlist: Playlist
    let trackID: String
    @ObservedObject private var store = PlaylistStore.shared

    private var isIncluded: Bool { store.contains(trackID, in: playlist.id) }

    var body: some View {
        Button {
            Haptics.selection()
            if isIncluded {
                store.removeTrack(trackID, from: playlist.id)
            } else {
                store.addTrack(trackID, to: playlist.id)
            }
        } label: {
            HStack(spacing: 12) {
                // Playlist icon (matches PlaylistRowView style)
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill((playlist.isFromRekordbox ? Color.secondary : Color.green).opacity(0.15))
                    Image(systemName: playlist.isFromRekordbox ? "music.note.list" : "plus.square.on.square")
                        .foregroundColor((playlist.isFromRekordbox ? Color.secondary : Color.green).opacity(0.7))
                        .font(.caption)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .foregroundColor(.primary)
                        .font(.body)
                    Text("\(playlist.trackIDs.count) track\(playlist.trackIDs.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isIncluded ? .accentColor : Color(.systemGray4))
                    .animation(.easeInOut(duration: 0.15), value: isIncluded)
            }
        }
    }
}

// MARK: – Quick new playlist (name + folder, then auto-adds the track)

private struct QuickNewPlaylistSheet: View {
    let trackID: String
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
                        if !n.isEmpty {
                            let id = store.createPlaylist(name: n, folderPath: folderPath)
                            store.addTrack(trackID, to: id)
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
