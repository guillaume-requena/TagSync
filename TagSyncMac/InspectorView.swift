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
