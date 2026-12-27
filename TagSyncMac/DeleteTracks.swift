import SwiftUI

extension View {
    /// Puts the tracks set in `ids` in the trash. No question asked: it can be undone from
    /// « Corbeille », and only emptying it deletes anything.
    func confirmDelete(_ ids: Binding<[String]?>) -> some View {
        onChange(of: ids.wrappedValue) { _, new in
            guard let new else { return }
            Library.shared.moveToTrash(new)
            ids.wrappedValue = nil
        }
    }
}

/// « Corbeille »: tracks deleted on the Mac or the iPhone wait here, still whole in Rekordbox
/// and Music. « Remettre » brings them back; deleting from here is the real thing.
struct TrashView: View {
    var library = Library.shared
    @State private var picked: Set<String> = []
    /// Entries about to be deleted for real (set to show the question).
    @State private var toDelete: Set<String>?

    var body: some View {
        if library.trash.isEmpty {
            ContentUnavailableView {
                Label("La corbeille est vide", systemImage: "trash")
            } description: {
                Text("Les morceaux supprimés sur le Mac ou l'iPhone attendent ici. Rien n'est effacé de Rekordbox tant que tu ne vides pas la corbeille.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $picked) {
                ForEach(library.trash.reversed()) { e in
                    TrashRow(entry: e, match: library.trashMatches[e.id])
                        .tag(e.id)
                }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { ids in
                if !ids.isEmpty { menu(for: ids) }
            }
            .onDeleteCommand { if !picked.isEmpty { ask(picked) } }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .confirmationDialog(question, isPresented: Binding(get: { toDelete != nil },
                                                               set: { if !$0 { toDelete = nil } }),
                                titleVisibility: .visible) {
                Button(deletable(toDelete ?? []).count > 1 ? "Supprimer les \(deletable(toDelete ?? []).count) morceaux"
                                                           : "Supprimer", role: .destructive) {
                    library.deleteForever(toDelete ?? [])
                    picked.subtract(toDelete ?? [])
                    toDelete = nil
                }
                Button("Annuler", role: .cancel) { toDelete = nil }
            } message: {
                Text("Retirés de Rekordbox (et de toutes ses playlists) dès qu'il est fermé, puis de Musique. Les fichiers vont à la corbeille du Mac, et Rekordbox est sauvegardé avant.")
            }
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<String>) -> some View {
        Button("Remettre") { library.restore(ids); picked.subtract(ids) }
        if !deletable(ids).isEmpty {
            Divider()
            Button("Supprimer définitivement…", role: .destructive) { ask(ids) }
        }
    }

    /// Entries that can leave for good: a found track is deleted, a missing one (already gone
    /// from Rekordbox) just leaves the list. Several fits stay until one is picked by hand.
    private func deletable(_ ids: Set<String>) -> [String] {
        ids.filter {
            switch library.trashMatches[$0] {
            case .found, .missing: true
            case .several, nil: false
            }
        }
    }

    /// Asks only when something would really be deleted; entries whose track is already gone
    /// leave at once, since there is nothing to undo.
    private func ask(_ ids: Set<String>) {
        let real = ids.contains { if case .found = library.trashMatches[$0] { true } else { false } }
        if real {
            toDelete = ids
        } else {
            library.deleteForever(ids)
            picked.subtract(ids)
        }
    }

    private var question: String {
        let n = deletable(toDelete ?? []).count
        if n == 1, let id = deletable(toDelete ?? []).first,
           case .found(let t) = library.trashMatches[id] {
            return "Supprimer définitivement « \(t.title) » ?"
        }
        return "Supprimer définitivement \(n) morceaux ?"
    }

    private var footer: some View {
        let all = Set(library.trash.map(\.id))
        let selected = picked.intersection(all)
        let target = selected.isEmpty ? all : selected
        return HStack(spacing: 10) {
            Text(library.trash.count > 1 ? "\(library.trash.count) morceaux" : "1 morceau")
                .foregroundStyle(.secondary)
            Spacer()
            Button(selected.isEmpty ? "Tout remettre" : "Remettre") {
                library.restore(target)
                picked.subtract(target)
            }
            Button(selected.isEmpty ? "Vider la corbeille…" : "Supprimer définitivement…", role: .destructive) {
                ask(target)
            }
            .disabled(deletable(target).isEmpty)
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
    }
}

private struct TrashRow: View {
    let entry: TrashEntry
    let match: Library.TrashMatch?

    private var track: Track? { if case .found(let t) = match { t } else { nil } }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let track {
                    ArtworkView(track: track, iconSize: 12, corner: 3)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                        .overlay(Image(systemName: "questionmark").foregroundStyle(.secondary))
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(track?.title ?? entry.title).lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(track == nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Label(entry.fromPhone ? "iPhone" : "Mac",
                  systemImage: entry.fromPhone ? "iphone" : "desktopcomputer")
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
        }
        .padding(.vertical, 2)
        .help(track?.path ?? "")
    }

    private var detail: String {
        switch match {
        case .found(let t):
            return [t.artist, t.bpmText, t.key].filter { !$0.isEmpty }.joined(separator: " · ")
        case .several(let n):
            return "\(entry.artist) · \(n) morceaux portent ce nom, aucun n'est supprimé : choisis dans la liste"
        case .missing, nil:
            return "\(entry.artist) · introuvable dans Rekordbox (déjà supprimé ou renommé)"
        }
    }
}
