import SwiftUI

// MARK: – Artist list (with alphabetical section index)

struct ArtistListView: View {
    @ObservedObject private var library  = MusicLibrary.shared
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var player   = PlayerController.shared
    @State private var searchText = ""

    private var taggedCountByArtist: [String: Int] {
        var counts: [String: Int] = [:]
        for artist in library.artistNames {
            counts[artist] = library.tracks(forArtist: artist)
                .filter { !tagStore.tags(for: $0.id).isEmpty }.count
        }
        return counts
    }

    var filteredArtists: [String] {
        guard !searchText.isEmpty else { return library.artistNames }
        return library.artistNames.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    // Group artists by first letter — normalise accented/special chars to A-Z or "#"
    private var sections: [(letter: String, artists: [String])] {
        var dict: [String: [String]] = [:]
        for artist in filteredArtists {
            let key = Self.sectionLetter(for: artist)
            dict[key, default: []].append(artist)
        }
        // # first, then A–Z
        let sorted = dict.keys.sorted { a, b in
            if a == "#" { return false }
            if b == "#" { return true }
            return a < b
        }
        return sorted.map { (letter: $0, artists: dict[$0]!) }
    }

    private static func sectionLetter(for name: String) -> String {
        guard let first = name.first else { return "#" }
        // Strip diacritics: Å→A, Æ→A, Ø→O, é→E, etc.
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
                } else if library.artistNames.isEmpty {
                    Text("No artists found").foregroundColor(.secondary)
                } else {

                    let counts = taggedCountByArtist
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
                                        ForEach(section.artists, id: \.self) { artist in
                                            NavigationLink(destination: ArtistDetailView(artist: artist)) {
                                                ArtistRowView(
                                                    artist:      artist,
                                                    trackCount:  library.tracks(forArtist: artist).count,
                                                    taggedCount: counts[artist] ?? 0,
                                                    firstTrack:  library.tracks(forArtist: artist).first
                                                )
                                            }
                                        }
                                    }
                                    .id(section.letter)
                                }
                            }
                            .listStyle(.plain)
                            .searchable(text: $searchText, prompt: "Search artists")
                            .safeAreaInset(edge: .bottom, spacing: 0) {
                                if player.isActive || ChallengeStore.shared.runsInBackground { MiniPlayerView() }
                            }

                            // Side index sits beside the List as a ZStack sibling,
                            // NOT as a List overlay — this means its frame is the
                            // NavigationView content area (below the nav bar), so
                            // centering with Spacers works correctly.
                            if searchText.isEmpty {
                                SectionIndexView(letters: letters) { letter in
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        proxy.scrollTo(letter, anchor: .top)
                                    }
                                }
                                // Top padding skips the large-title + search-bar area
                                // so GeometryReader only measures the actual list zone.
                                .padding(.top, 70)
                                .padding(.bottom, player.isActive ? 90 : 70)
                                .padding(.trailing, 4)
                                .allowsHitTesting(true)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Artists")
        }
    }
}

// MARK: – Alphabetical side index

struct SectionIndexView: View {
    let letters: [String]
    let onSelect: (String) -> Void

    @State private var lastSelected: String? = nil
    @State private var dragIndex:    Int?    = nil

    var body: some View {
        GeometryReader { geo in
            // Slot height: fills 80 % of available space, but capped so
            // Artists (26 letters) don't feel too cramped.
            let rawSlot = geo.size.height * 0.80 / CGFloat(max(1, letters.count))
            let slotH   = max(14, min(26, rawSlot))
            let usableH = slotH * CGFloat(letters.count)
            // Top margin so the strip is centred within the geo frame
            let topMargin = (geo.size.height - usableH) / 2

            Color.clear
                // ── Strip – centred, fixed size, doesn't shift ─────────────
                .overlay(alignment: .center) {
                    VStack(spacing: 0) {
                        ForEach(Array(letters.enumerated()), id: \.element) { idx, letter in
                            Text(letter)
                                .font(.system(size: 10, weight: dragIndex == idx ? .black : .semibold))
                                .foregroundColor(.accentColor)
                                .scaleEffect(dragIndex == idx ? 1.3 : 1.0)
                                .frame(width: 18, height: slotH)
                                .contentShape(Rectangle())
                                .onTapGesture { onSelect(letter) }
                        }
                    }
                    .frame(height: usableH)
                    .padding(.horizontal, 3)
                    .background(
                        Capsule()
                            .fill(Color(.secondarySystemBackground).opacity(0.9))
                            .shadow(color: .black.opacity(0.12), radius: 4, x: 0, y: 2)
                    )
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                let idx = max(0, min(letters.count - 1, Int(value.location.y / slotH)))
                                withAnimation(.easeOut(duration: 0.08)) { dragIndex = idx }
                                let letter = letters[idx]
                                if letter != lastSelected {
                                    lastSelected = letter
                                    Haptics.selection()   // a tick per letter, like the system index
                                    onSelect(letter)
                                }
                            }
                            .onEnded { _ in
                                withAnimation(.easeOut(duration: 0.15)) { dragIndex = nil }
                                lastSelected = nil
                            }
                    )
                }
                // ── Bubble – separate overlay so it NEVER touches layout ────
                // The bubble is 56 pt wide; putting it inside the ZStack caused
                // the 26 pt frame to overflow and shift the strip off-screen.
                .overlay(alignment: .center) {
                    if let idx = dragIndex {
                        let bubbleY = topMargin + CGFloat(idx) * slotH + slotH / 2
                                      - geo.size.height / 2
                        Text(letters[idx])
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .frame(width: 56, height: 56)
                            .background(Color.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            // x: move left of the strip (strip centre ≈ geo centre)
                            .offset(x: -(geo.size.width / 2 + 50), y: bubbleY)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.6).combined(with: .opacity),
                                removal:   .opacity
                            ))
                            .allowsHitTesting(false)
                    }
                }
        }
        .frame(width: 26)
    }
}

// MARK: – Artist row

struct ArtistRowView: View {
    let artist:      String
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
                    Image(systemName: "person.fill").foregroundColor(.accentColor.opacity(0.5))
                }
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(artist).font(.body).lineLimit(1)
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

// MARK: – Artist detail

struct ArtistDetailView: View {
    let artist: String
    @ObservedObject private var library = MusicLibrary.shared
    var body: some View {
        TrackListContent(tracks: library.tracks(forArtist: artist), title: artist, showSearch: false)
    }
}
