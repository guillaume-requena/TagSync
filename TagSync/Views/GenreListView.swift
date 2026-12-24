import SwiftUI

struct GenreListView: View {
    @ObservedObject private var library  = MusicLibrary.shared
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var player   = PlayerController.shared
    @State private var searchText = ""

    private var taggedCountByGenre: [String: Int] {
        var counts: [String: Int] = [:]
        for genre in library.genreNames {
            counts[genre] = library.tracks(forGenre: genre)
                .filter { !tagStore.tags(for: $0.id).isEmpty }.count
        }
        return counts
    }

    var filteredGenres: [String] {
        guard !searchText.isEmpty else { return library.genreNames }
        return library.genreNames.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    // Group genres by normalised first letter (# → A–Z), same logic as Artists
    private var sections: [(letter: String, genres: [String])] {
        var dict: [String: [String]] = [:]
        for genre in filteredGenres {
            let key = Self.sectionLetter(for: genre)
            dict[key, default: []].append(genre)
        }
        let sorted = dict.keys.sorted { a, b in
            if a == "#" { return true }
            if b == "#" { return false }
            return a < b
        }
        return sorted.map { (letter: $0, genres: dict[$0]!) }
    }

    private static func sectionLetter(for name: String) -> String {
        guard let first = name.first else { return "#" }
        let base = String(first)
            .folding(options: .diacriticInsensitive, locale: .current)
            .uppercased()
        guard let c = base.first, c >= "A", c <= "Z" else { return "#" }
        return String(c)
    }

    var body: some View {
        NavigationView {
            Group {
                if library.isLoading {
                    ProgressView("Loading…")
                } else if library.genreNames.isEmpty {
                    Text("No genres found").foregroundColor(.secondary)
                } else {
                    let counts = taggedCountByGenre
                    let sects  = sections
                    let letters = sects.map(\.letter)

                    ScrollViewReader { proxy in
                        ZStack(alignment: .trailing) {
                            List {
                                ForEach(sects, id: \.letter) { section in
                                    Section(header: Text(section.letter)
                                        .font(.caption.bold())
                                        .foregroundColor(.secondary)
                                    ) {
                                        ForEach(section.genres, id: \.self) { genre in
                                            NavigationLink(destination: GenreDetailView(genre: genre)) {
                                                GenreRowView(
                                                    genre:       genre,
                                                    trackCount:  library.tracks(forGenre: genre).count,
                                                    taggedCount: counts[genre] ?? 0,
                                                    firstTrack:  library.tracks(forGenre: genre).first
                                                )
                                            }
                                        }
                                    }
                                    .id(section.letter)
                                }
                            }
                            .listStyle(.plain)
                            .searchable(text: $searchText, prompt: "Search genres")
                            .safeAreaInset(edge: .bottom, spacing: 0) {
                                if player.isActive || ChallengeStore.shared.runsInBackground { MiniPlayerView() }
                            }

                            if searchText.isEmpty {
                                SectionIndexView(letters: letters) { letter in
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        proxy.scrollTo(letter, anchor: .top)
                                    }
                                }
                                .padding(.top, 70)
                                .padding(.bottom, player.isActive ? 90 : 70)
                                .padding(.trailing, 4)
                                .allowsHitTesting(true)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Genres")
        }
    }
}

// MARK: – Genre row

struct GenreRowView: View {
    let genre:       String
    let trackCount:  Int
    let taggedCount: Int
    let firstTrack:  Track?

    var body: some View {
        HStack(spacing: 10) {
            if let t = firstTrack {
                TrackArtworkView(track: t, size: 38)
            } else {
                ZStack {
                    Color.accentColor.opacity(0.12)
                    Image(systemName: "music.quarternote.3").foregroundColor(.accentColor.opacity(0.5))
                }
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(genre).font(.body).lineLimit(1)
                Text("\(trackCount) track\(trackCount == 1 ? "" : "s")")
                    .font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            if taggedCount > 0 {
                Text("\(taggedCount) tagged").font(.caption2).foregroundColor(.accentColor)
            }
        }
        .padding(.vertical, 0)
    }
}

// MARK: – Genre detail

struct GenreDetailView: View {
    let genre: String
    @ObservedObject private var library = MusicLibrary.shared
    var body: some View {
        TrackListContent(tracks: library.tracks(forGenre: genre), title: genre, showSearch: false)
    }
}
