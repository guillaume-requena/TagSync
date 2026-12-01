import SwiftUI

struct InspectorView: View {
    let selection: Set<Track.ID>
    var library = Library.shared
    @State private var newTag: [TagCategory: String] = [:]

    private var track: Track? {
        selection.count == 1 ? selection.first.flatMap { library.byId[$0] } : nil
    }

    var body: some View {
        if let t = track {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ArtworkView(track: t)
                    CoverOffer(track: t)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.headline).textSelection(.enabled)
                        Text(t.artist).foregroundStyle(.secondary).textSelection(.enabled)
                    }

                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                        info("BPM", t.bpmText)
                        info("Clé", t.key)
                        info("Durée", t.durationText)
                        info("Genre", t.genre)
                        info("Label", t.label)
                        info("Album", t.album)
                        info("Ajouté", t.addedDate)
                    }
                    .font(.callout)

                    HStack {
                        Text("Note").foregroundStyle(.secondary)
                        RatingView(rating: t.rating) { library.setRating($0, for: t.id) }
                            .scaleEffect(1.4, anchor: .leading)
                    }

                    ForEach(TagCategory.allCases) { cat in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(cat.title).font(.subheadline.weight(.semibold))
                            FlowLayout {
                                ForEach(library.myTags[cat] ?? [], id: \.self) { name in
                                    let on = t.tags(cat).contains(name)
                                    Chip(text: name, selected: on) { library.toggleTag(name, cat, for: t.id) }
                                }
                            }
                            TextField("Nouveau tag…", text: Binding(get: { newTag[cat] ?? "" },
                                                                    set: { newTag[cat] = $0 }))
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .onSubmit {
                                    let name = (newTag[cat] ?? "").trimmingCharacters(in: .whitespaces)
                                    guard !name.isEmpty else { return }
                                    library.addTagValue(name, to: cat)
                                    if !t.tags(cat).contains(name) { library.toggleTag(name, cat, for: t.id) }
                                    newTag[cat] = ""
                                }
                        }
                    }

                    Text("Les modifs sont écrites dans Rekordbox dès qu'il est fermé.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView(selection.isEmpty ? "Aucun morceau sélectionné" : "\(selection.count) morceaux sélectionnés",
                                   systemImage: "music.note")
        }
    }

    @ViewBuilder
    private func info(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }
}

/// Under the artwork: a cover found online, with buttons to write it into the MP3 or reject it.
struct CoverOffer: View {
    let track: Track
    var covers = Covers.shared
    @State private var busy = false

    var body: some View {
        let id = track.id
        Group {
        if covers.searching.contains(id) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Recherche de la pochette (Deezer, iTunes, Bandcamp)…")
            }
            .font(.caption).foregroundStyle(.secondary)
        } else if covers.notFound.contains(id) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text("Pas de pochette trouvée (ni Deezer, ni iTunes, ni Bandcamp).")
                Spacer(minLength: 0)
                Button("Réessayer") { Task { await covers.retry(track) } }
                    .controlSize(.small)
            }
            .font(.caption).foregroundStyle(.secondary)
        } else if covers.written.contains(id) {
            Label("Pochette écrite dans le MP3. Dans Rekordbox : clic droit › Recharger le tag.",
                  systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        } else if covers.images[id] != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let f = covers.info[id] {
                    Text("Pochette trouvée sur \(f.source) · « \(f.artist) – \(f.title) »")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        busy = true
                        Task { await covers.commit(track); busy = false }
                    } label: {
                        Label("Écrire dans le MP3", systemImage: "square.and.arrow.down")
                    }
                    .disabled(busy || !track.path.lowercased().hasSuffix(".mp3"))
                    .help("Ajoute cette pochette au fichier. Rien d'autre n'est modifié.")
                    Button(role: .destructive) { covers.reject(track) } label: {
                        Label("Pas la bonne", systemImage: "xmark")
                    }
                    .disabled(busy)
                }
                .controlSize(.small)
                if let e = covers.error[id] {
                    Text(e).font(.caption).foregroundStyle(.red)
                }
            }
        }
        }
        // Selecting a track is enough: no need to play it for the search to start.
        .task(id: id) { await covers.lookup(track) }
    }
}
