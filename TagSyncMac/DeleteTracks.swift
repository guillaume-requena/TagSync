import SwiftUI

extension View {
    /// Asks before deleting the tracks put in `ids` (set it to show the question).
    func confirmDelete(_ ids: Binding<[String]?>) -> some View {
        modifier(ConfirmDelete(ids: ids))
    }
}

private struct ConfirmDelete: ViewModifier {
    @Binding var ids: [String]?
    var library = Library.shared

    func body(content: Content) -> some View {
        let tracks = (ids ?? []).compactMap { library.byId[$0] }
        content.confirmationDialog(title(tracks), isPresented: Binding(get: { ids != nil }, set: { if !$0 { ids = nil } }),
                                   titleVisibility: .visible) {
            Button(tracks.count > 1 ? "Supprimer les \(tracks.count) morceaux" : "Supprimer", role: .destructive) {
                library.deleteTracks(tracks.map(\.id))
                ids = nil
            }
            Button("Annuler", role: .cancel) { ids = nil }
        } message: {
            Text("Retiré\(tracks.count > 1 ? "s" : "") de Rekordbox (et de toutes ses playlists) dès qu'il est fermé, puis de Musique. Le fichier va à la corbeille, et Rekordbox est sauvegardé avant.")
        }
    }

    private func title(_ tracks: [Track]) -> String {
        if tracks.count == 1, let t = tracks.first {
            return "Supprimer « \(t.title) »\(t.artist.isEmpty ? "" : " de \(t.artist)") de ta bibliothèque ?"
        }
        return "Supprimer \(tracks.count) morceaux de ta bibliothèque ?"
    }
}
