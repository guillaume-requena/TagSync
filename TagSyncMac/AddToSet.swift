import SwiftUI

/// « + » like Spotify: add the track to one of your sets (a tick shows the sets it's already in;
/// picking one of those removes it).
struct AddToSetButton: View {
    let trackId: String
    var library = Library.shared

    var body: some View {
        let sets = library.setPlaylists
        let inAny = sets.contains { $0.trackIds.contains(trackId) }
        Menu {
            ForEach(sets) { p in
                let isIn = p.trackIds.contains(trackId)
                Button {
                    if isIn { library.remove([trackId], from: p.id) } else { library.add([trackId], to: p.id) }
                } label: {
                    if isIn { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                }
            }
            if !sets.isEmpty { Divider() }
            Button("Nouveau set…") {
                let p = library.createPlaylist(named: "Nouveau set", with: [trackId])
                library.source = .playlist(p.id)
            }
        } label: {
            Image(systemName: inAny ? "checkmark.circle.fill" : "plus.circle")
                .font(.title3)
                .foregroundStyle(inAny ? Theme.accent : .secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(inAny ? "Dans tes sets · clique pour en ajouter ou en retirer" : "Ajouter à un set")
    }
}

/// What follows the pointer while dragging a track onto a set.
struct DragPreview: View {
    let track: Track
    var body: some View {
        HStack(spacing: 8) {
            ArtworkView(track: track, iconSize: 12, corner: 4).frame(width: 32, height: 32)
            Text(track.title).font(.callout.weight(.medium)).lineLimit(1)
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
