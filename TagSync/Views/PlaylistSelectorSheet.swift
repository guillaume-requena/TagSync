import SwiftUI

/// Sheet presented when the user swipes to "Add to Playlist" on a track row.
/// Shows existing playlists with a checkmark if the track is already in them,
/// plus a "New Playlist" option that creates one and adds the track immediately.
struct PlaylistSelectorSheet: View {
    let trackID: String
    @ObservedObject private var store = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showNewPlaylistSheet = false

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

                // ── Existing playlists (flat, all of them) ─────────────────
                if !store.playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(store.playlists.sorted {
                            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                        }) { playlist in
                            Button {
                                if store.contains(trackID, in: playlist.id) {
                                    store.removeTrack(trackID, from: playlist.id)
                                } else {
                                    store.addTrack(trackID, to: playlist.id)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    // Folder breadcrumb for context
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(playlist.name)
                                            .foregroundColor(.primary)
                                        if !playlist.folderPath.isEmpty {
                                            Text(playlist.folderPath.components(separatedBy: "/").joined(separator: " › "))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        Text("\(playlist.trackIDs.count) track\(playlist.trackIDs.count == 1 ? "" : "s")")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if store.contains(trackID, in: playlist.id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.accentColor)
                                    } else {
                                        Image(systemName: "circle")
                                            .foregroundColor(Color(.systemGray4))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showNewPlaylistSheet) {
                QuickNewPlaylistSheet(trackID: trackID)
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
