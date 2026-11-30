import SwiftUI

struct SidebarView: View {
    @Bindable var library = Library.shared
    @State private var showNewSet = false
    @State private var newName = ""

    var body: some View {
        List(selection: Binding(get: { library.source }, set: { library.source = $0 ?? .library })) {
            Section {
                Label("Bibliothèque", systemImage: "music.note.list")
                    .badge(library.tracks.count)
                    .tag(Source.library)
            }

            Section {
                ForEach(library.setPlaylists) { p in
                    row(p, icon: "music.note.list", editable: true)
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

            ForEach(library.rekordboxFolders, id: \.folder) { group in
                Section(group.folder.isEmpty ? "Rekordbox" : "Rekordbox › \(group.folder)") {
                    ForEach(group.playlists) { p in
                        row(p, icon: "list.bullet", editable: false)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .sheet(isPresented: $showNewSet) {
            NewSetSheet(name: $newName) { name in
                let p = library.createPlaylist(named: name)
                library.source = .playlist(p.id)
            }
        }
    }

    private func row(_ p: Playlist, icon: String, editable: Bool) -> some View {
        HStack {
            Label(p.name, systemImage: icon)
            Spacer()
            if p.pending {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(.orange)
                    .help("Sera écrit dans Rekordbox à sa fermeture")
            }
            Text("\(p.trackIds.count)").foregroundStyle(.secondary).monospacedDigit()
        }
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
        .contextMenu {
            if editable {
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
    var onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nouveau set").font(.headline)
            TextField("Nom", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit(create)
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                Button("Créer", action: create)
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
