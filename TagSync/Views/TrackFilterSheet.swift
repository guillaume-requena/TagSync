import SwiftUI

/// The one Filter button of a track list: tagged or not, playlists, rating, tags and genre
/// in a single sheet.
struct TrackFilterButton: View {
    let genres: [String]
    @Binding var selectedGenres: Set<String>
    @Binding var tagMode: TagFilterMode
    @Binding var playlistMode: PlaylistFilterMode
    @Binding var selectedTags: Set<String>
    @Binding var minRating: Int
    let onChanged: () -> Void
    @State private var showSheet = false

    private var isActive: Bool {
        !selectedGenres.isEmpty || !selectedTags.isEmpty || minRating > 0 || tagMode != .all || playlistMode != .all
    }

    var body: some View {
        Button { showSheet = true } label: {
            Image(systemName: isActive ? "line.3.horizontal.decrease.circle.fill"
                                       : "line.3.horizontal.decrease.circle")
                .foregroundColor(isActive ? .accentColor : .primary)
        }
        .accessibilityLabel("Filtres")
        .accessibilityValue(isActive ? "actifs" : "aucun")
        .sheet(isPresented: $showSheet) {
            TrackFilterSheet(genres: genres, selectedGenres: $selectedGenres, tagMode: $tagMode,
                             playlistMode: $playlistMode, selectedTags: $selectedTags, minRating: $minRating, onChanged: onChanged)
        }
    }
}

/// Every group starts folded, with what it filters on shown in its row: the sheet fits on
/// one screen, and a long list (genres, a tag category) opens only when you want it.
struct TrackFilterSheet: View {
    let genres: [String]
    @Binding var selectedGenres: Set<String>
    @Binding var tagMode: TagFilterMode
    @Binding var playlistMode: PlaylistFilterMode
    @Binding var selectedTags: Set<String>
    @Binding var minRating: Int
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var tagDefs = TagDefinitions.shared
    @State private var open: Set<String> = []

    private var isActive: Bool {
        !selectedGenres.isEmpty || !selectedTags.isEmpty || minRating > 0 || tagMode != .all || playlistMode != .all
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Morceaux") {
                    Picker("Tags", selection: Binding(get: { tagMode }, set: { tagMode = $0; onChanged() })) {
                        Text("Tous").tag(TagFilterMode.all)
                        Text("Tagués").tag(TagFilterMode.tagged)
                        Text("Non tagués").tag(TagFilterMode.untagged)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Tags")
                    Picker("Playlists", selection: Binding(get: { playlistMode }, set: { playlistMode = $0; onChanged() })) {
                        Text("Tous").tag(PlaylistFilterMode.all)
                        Text("En playlist").tag(PlaylistFilterMode.inPlaylist)
                        Text("Hors playlist").tag(PlaylistFilterMode.outside)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Playlists")
                }

                Section("Note") {
                    ratingRow
                }

                Section("Tags") {
                    ForEach(tagDefs.categories) { category in
                        group(id: "tag." + category.id, title: category.name,
                              summary: summary(category.tags.filter(selectedTags.contains))) {
                            ForEach(category.tags, id: \.self) { tag in
                                checkRow(tag, on: selectedTags.contains(tag)) {
                                    toggle(tag, in: &selectedTags)
                                }
                            }
                        }
                    }
                }

                if !genres.isEmpty {
                    Section("Genre") {
                        group(id: "genre", title: "Genres",
                              summary: summary(genres.filter(selectedGenres.contains))) {
                            ForEach(genres, id: \.self) { genre in
                                checkRow(genre, on: selectedGenres.contains(genre)) {
                                    toggle(genre, in: &selectedGenres)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Filtres")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Réinitialiser") {
                        selectedGenres.removeAll()
                        selectedTags.removeAll()
                        tagMode = .all
                        playlistMode = .all
                        minRating = 0
                        onChanged()
                    }
                    .disabled(!isActive)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Pieces

    /// At least N stars; the same star again goes back to « toutes ».
    private var ratingRow: some View {
        HStack(spacing: 4) {
            Text(minRating == 0 ? "Toutes" : "Au moins")
                .foregroundStyle(.secondary)
            Spacer()
            ForEach(1...5, id: \.self) { n in
                Button {
                    minRating = minRating == n ? 0 : n
                    Haptics.selection()
                    onChanged()
                } label: {
                    Image(systemName: n <= minRating ? "star.fill" : "star")
                        .font(.title3)
                        .foregroundStyle(n <= minRating ? Color.orange : Color.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Note minimale")
        .accessibilityValue(minRating == 0 ? "toutes" : "\(minRating) étoile\(minRating > 1 ? "s" : "")")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: minRating = min(minRating + 1, 5)
            case .decrement: minRating = max(minRating - 1, 0)
            @unknown default: break
            }
            onChanged()
        }
    }

    private func group<Content: View>(id: String, title: String, summary: String,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { open.contains(id) },
            set: { expanded in
                withAnimation(Motion.standard) {
                    if expanded { open.insert(id) } else { open.remove(id) }
                }
            })) {
            content()
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(summary == "Tous" ? Color.secondary : Color.accentColor)
                    .lineLimit(1)
            }
        }
    }

    private func checkRow(_ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func summary(_ picked: [String]) -> String {
        switch picked.count {
        case 0: return "Tous"
        case 1, 2: return picked.joined(separator: ", ")
        default: return "\(picked.count) choisis"
        }
    }

    private func toggle(_ value: String, in set: inout Set<String>) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
        Haptics.selection()
        onChanged()
    }
}

/// The Défi, alone at the top left of All Tracks: a flame with the streak. Its own view, so the
/// track list doesn't redraw when the Défi changes.
struct ChallengeToolbarButton: View {
    @ObservedObject private var store = ChallengeStore.shared

    var body: some View {
        let done = store.doneToday
        let quota = store.quotaToday
        let left = max(quota - done, 0)
        let met = quota > 0 && done >= quota
        let streak = store.streak
        Button { store.isPresented = true } label: {
            // The streak, 0 included: days in a row the goal was met. Orange even at 0, as an
            // invitation; the flame fills once today's goal is met.
            // Flame and number at the bar's icon size (17 pt), with a little air between them.
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: met ? "flame.fill" : "flame")
                    .font(.system(size: 17, weight: .semibold))
                Text("\(streak)")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundColor(.orange)
        }
        // The goal of a new day needs the count of tracks left: counted once the library is in.
        .onReceive(MusicLibrary.shared.$tracks) { tracks in
            if !tracks.isEmpty { store.refresh() }
        }
        .accessibilityLabel("Défi")
        .accessibilityValue("\(ChallengeData.streakText(streak)), "
                            + (quota == 0 ? "jour de repos"
                               : met ? "objectif atteint" : "encore \(left) morceau\(left > 1 ? "x" : "")"))
    }
}
