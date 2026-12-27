import SwiftUI
import MediaPlayer

// MARK: – Artwork thumbnail

struct TrackArtworkView: View {
    let track: Track
    var size: CGFloat = 42

    @State private var image: UIImage? = nil

    var body: some View {
        Group {
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.accentColor.opacity(0.12)
                    Image(systemName: "music.note")
                        .foregroundColor(.accentColor.opacity(0.5))
                        .font(.system(size: size * 0.38))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
        .onAppear { loadArtwork() }
    }

    private func loadArtwork() {
        guard image == nil else { return }
        let s = CGSize(width: size * 2, height: size * 2)
        DispatchQueue.global(qos: .utility).async {
            let img = MusicLibrary.shared.artwork(for: track, size: s)
            DispatchQueue.main.async { self.image = img }
        }
    }
}

// MARK: – Sort options

enum TrackSortOrder: String, CaseIterable, Identifiable {
    case title  = "Title"
    case artist = "Artist"
    case bpm    = "BPM"
    case rating = "Rating"
    var id: Self { self }
}

// MARK: – Tag filter state

enum TagFilterMode: Equatable { case all, tagged, untagged }

// MARK: – Tag filter button

struct TagFilterButton: View {
    @Binding var tagFilter: TagFilterMode
    let onChanged: () -> Void

    private var icon: String {
        tagFilter == .untagged ? "tag" : "tag.fill"
    }
    private var color: Color {
        switch tagFilter {
        case .all:      return .white
        case .tagged:   return .accentColor
        case .untagged: return .orange
        }
    }

    var body: some View {
        Button {
            switch tagFilter {
            case .all:      tagFilter = .tagged
            case .tagged:   tagFilter = .untagged
            case .untagged: tagFilter = .all
            }
            onChanged()
        } label: {
            Image(systemName: icon).foregroundColor(color)
        }
    }
}

// MARK: – Playlist filter (all → in a playlist → in none, like the tag filter)

enum PlaylistFilterMode: Equatable { case all, inPlaylist, outside }

struct PlaylistFilterButton: View {
    @Binding var mode: PlaylistFilterMode
    let onChanged: () -> Void

    /// The same symbol in every mode, like the tag filter: filled, or empty (in orange)
    /// for tracks in no playlist. Only iOS 26 has a filled and an empty playlist symbol.
    private var icon: String {
        guard #available(iOS 26.0, *) else { return "music.note.list" }
        return mode == .outside ? "music.note.square.stack" : "music.note.square.stack.fill"
    }
    private var color: Color {
        switch mode {
        case .all:        return .white
        case .inPlaylist: return .accentColor
        case .outside:    return .orange
        }
    }

    var body: some View {
        Button {
            switch mode {
            case .all:        mode = .inPlaylist
            case .inPlaylist: mode = .outside
            case .outside:    mode = .all
            }
            onChanged()
        } label: {
            Image(systemName: icon).foregroundColor(color)
        }
    }
}

// MARK: – Stale-result guard (class so mutations don't trigger re-renders)

private final class RecomputeVersionBox: ObservableObject {
    var version = 0  // plain var, NOT @Published → no objectWillChange, no extra renders
    /// The list as of the last body pass. `onChange` runs the closure made at the pass before
    /// the change, so reading `tracks` there gave the old list: a track put in the trash stayed,
    /// a track put back didn't come back, until something else filtered the list again.
    var tracks: [Track] = []
}

// MARK: – Reusable track list

struct TrackListContent: View {
    let tracks: [Track]
    let title: String
    var showSearch:     Bool = true
    var showSortPicker: Bool = true

    // Explicit init: the synthesised one becomes private because @State properties are private.
    /// The Défi flame, on the All Tracks list only.
    var showChallenge:  Bool = false

    init(tracks: [Track], title: String, showSearch: Bool = true, showSortPicker: Bool = true,
         showChallenge: Bool = false) {
        self.tracks         = tracks
        self.title          = title
        self.showSearch     = showSearch
        self.showSortPicker = showSortPicker
        self.showChallenge  = showChallenge
    }

    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var player   = PlayerController.shared
    @ObservedObject private var playlistStore = PlaylistStore.shared

    @State private var searchText            = ""
    @State private var tagFilter: TagFilterMode  = .all
    @State private var playlistFilter: PlaylistFilterMode = .all
    @State private var filterKeyCompat       = false
    @State private var filterGenres: Set<String> = []
    @State private var filterTags:   Set<String> = []
    @State private var filterMinRating       = 0
    @State private var showSyncSheet         = false
    @State private var sortOrder: TrackSortOrder = .bpm
    @State private var cachedSorted: [Track]     = []
    @State private var tagSheetTrack:        Track? = nil
    @State private var playlistSheetTrack:   Track? = nil
    // Non-publishing counter to discard stale background results.
    // Using @StateObject (class) with a plain var — not @Published — so incrementing
    // it never triggers a SwiftUI re-render and can't bleed into ongoing animations.
    @StateObject private var versionBox = RecomputeVersionBox()
    // Incremented to trigger a scroll-to-playing-track after key filter is toggled.
    @State private var scrollTrigger = 0

    // BPM decade indicator shown while crossing a decade boundary
    @State private var bpmLabel:           String            = ""
    @State private var bpmLabelVisible:    Bool              = false
    @State private var bpmTrackingEnabled: Bool              = false
    @State private var bpmHideWork:        DispatchWorkItem? = nil
    @State private var lastShownDecade:    Int               = -1

    // MARK: Computed helpers

    var taggedCount: Int { tracks.filter { !tagStore.tags(for: $0.id).isEmpty }.count }

    private var countBarLabel: String {
        let total      = cachedSorted.count
        let tagged     = cachedSorted.filter { !tagStore.tags(for: $0.id).isEmpty }.count
        let isFiltered = total < tracks.count
        if playlistFilter == .outside { return "\(total) track\(total == 1 ? "" : "s") in no playlist" }
        if playlistFilter == .inPlaylist && tagFilter == .all { return "\(total) track\(total == 1 ? "" : "s") in playlists" }
        switch tagFilter {
        case .tagged:   return "\(total) tagged track\(total == 1 ? "" : "s")"
        case .untagged: return "\(total) untagged track\(total == 1 ? "" : "s")"
        case .all:
            return isFiltered
                ? "\(tagged) tagged · \(total) track\(total == 1 ? "" : "s") shown"
                : "\(tagged) tagged · \(total) track\(total == 1 ? "" : "s")"
        }
    }

    private var availableGenres: [String] {
        Array(Set(tracks.map { $0.genre }.filter { !$0.isEmpty })).sorted()
    }

    private var nowPlayingCamelotKey: CamelotKey? {
        guard !player.nowPlayingTrackID.isEmpty else { return nil }
        return CamelotKey(tagStore.tags(for: player.nowPlayingTrackID).key)
    }

    private func keyCompatibility(for track: Track) -> CamelotKey.Compatibility {
        guard let playingKey = nowPlayingCamelotKey else { return .none }
        guard let trackKey   = CamelotKey(tagStore.tags(for: track.id).key) else { return .none }
        let c = playingKey.compatibility(with: trackKey)
        return (c == .perfect || c == .compatible) ? c : .none
    }

    // MARK: Row

    @ViewBuilder
    private func trackRow(_ track: Track) -> some View {
        TrackRowView(
            track: track,
            queue: cachedSorted,
            tags: tagStore.tags(for: track.id),
            isCurrentTrack: player.isActive && player.nowPlayingTrackID == track.id,
            isPlaying: player.isPlaying,
            keyCompatibility: keyCompatibility(for: track),
            onTagTap: { tagSheetTrack = track }
        )
        // Swipe buttons show their icon only, here and in every list: with a title, iOS drew
        // it under the icon on tall rows and beside it on short ones, two looks side by side.
        // The title stays for VoiceOver.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { PlayerController.shared.addToUpNext(track) } label: {
                Label("Next Up", systemImage: "text.line.first.and.arrowtriangle.forward").labelStyle(.iconOnly)
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // To the trash, not deleted: it can be put back until the next sync, and only the
            // Mac deletes it for real.
            Button(role: .destructive) { moveToTrash(track) } label: {
                Label("Supprimer", systemImage: "trash").labelStyle(.iconOnly)
            }
            Button { playlistSheetTrack = track } label: {
                Label("Playlist", systemImage: "music.note.list").labelStyle(.iconOnly)
            }
            .tint(.purple)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
        .onAppear {
            guard bpmTrackingEnabled, sortOrder == .bpm else { return }
            let bpm = track.bpm > 0 ? track.bpm : tagStore.tags(for: track.id).bpm
            guard bpm > 0 else { return }
            let decade = (Int(bpm) / 10) * 10
            guard decade != lastShownDecade else { return }  // only on boundary crossing
            lastShownDecade = decade
            showBPMLabel("\(decade) BPM")
        }
    }

    /// The row leaves at once, with the list's own delete slide. The library drops the track
    /// from its lists too, but this list is filtered and sorted again on another thread, and
    /// until then (or for good, when that pass still read the old list) the row stayed.
    private func moveToTrash(_ track: Track) {
        withAnimation(Motion.standard) { cachedSorted.removeAll { $0.id == track.id } }
        PhoneTrash.shared.add(track)
    }

    // MARK: Body

    var body: some View {
        let _ = (versionBox.tracks = tracks)
        ScrollViewReader { proxy in
            List {
                if !cachedSorted.isEmpty {
                    ShuffleRow { RandomPlay.shuffle(cachedSorted) }
                }
                ForEach(cachedSorted) { track in
                    trackRow(track)
                }
            }
            .listStyle(.plain)
            .if(showSearch) { $0.searchable(text: $searchText, prompt: "Title or artist") }
            .onChange(of: scrollTrigger) { _ in
                // Defer by one run-loop so the List finishes laying out the new
                // filtered data before we ask it to scroll — otherwise it scrolls
                // based on the old layout and the item ends up at the top.
                DispatchQueue.main.async {
                    proxy.scrollTo(player.nowPlayingTrackID, anchor: .center)
                }
            }
            // BPM decade label — floats in the centre while scrolling
            .overlay {
                if bpmLabelVisible {
                    Text(bpmLabel)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: bpmLabelVisible)
        }
        .navigationTitle(title)
        // No title on the root list: the tab says where you are, and the bar is full.
        .navigationBarTitleDisplayMode(title.isEmpty ? .inline : .automatic)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                HStack(spacing: 12) {
                    LibraryWarningButton()
                    // The Défi alone up here; the filters are all in the Filter sheet.
                    if showChallenge { ChallengeToolbarButton() }
                }
                .padding(.horizontal, Self.slotInset)
            }
            // One item holding all the buttons, so iOS never folds some into a "…" menu.
            // Each button gets the same slot and the row the same inset at both ends, so
            // the gaps look even and nothing hugs the edge of the glass.
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: Self.slotGap) {
                    keyCompatChip
                        .frame(height: Self.slot)
                        // The icons sit a little inside their slots; the key's box doesn't.
                        .padding(.leading, 3)
                    // Tagged, playlists, rating, tags and genre together in one sheet.
                    TrackFilterButton(
                        genres: showSortPicker ? availableGenres : [],
                        selectedGenres: $filterGenres,
                        tagMode: $tagFilter,
                        playlistMode: $playlistFilter,
                        selectedTags: $filterTags,
                        minRating: $filterMinRating,
                        onChanged: { recompute() }
                    )
                    .frame(width: Self.slot, height: Self.slot)
                    if showSortPicker {
                        Menu {
                            Picker("Sort by", selection: $sortOrder) {
                                ForEach(TrackSortOrder.allCases) { order in
                                    Label(order.rawValue, systemImage: sortIcon(for: order)).tag(order)
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .frame(width: Self.slot, height: Self.slot)
                        }
                    }
                    // Tracks spotted in screenshots of music players.
                    if showChallenge { WishlistToolbarButton(slot: Self.slot) }
                    SyncToolbarButton(slot: Self.slot) { showSyncSheet = true }
                }
                .padding(.horizontal, Self.slotInset)
            }
        }
        .sheet(isPresented: $showSyncSheet) { SyncView() }
        .sheet(item: $tagSheetTrack)      { track in NavigationView { TrackTagView(track: track) } }
        .sheet(item: $playlistSheetTrack) { track in PlaylistSelectorSheet(trackID: track.id) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if player.isActive || ChallengeStore.shared.runsInBackground { MiniPlayerView() }
                Text(countBarLabel)
                    .font(.caption).foregroundColor(.secondary)
                    .padding(.vertical, 6).frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial)
            }
        }
        .onAppear        { recompute(thenScroll: true) }
        .onChange(of: tracks.count)    { _ in recompute() }
        .onChange(of: searchText)      { _ in recompute() }
        .onChange(of: playlistStore.playlists.reduce(0) { $0 + $1.trackIDs.count }) { _ in
            if playlistFilter != .all { recompute() }
        }
        .onChange(of: sortOrder)       { _ in recompute(thenScroll: true) }
        .onChange(of: player.isActive) { active in
            if !active && filterKeyCompat { filterKeyCompat = false; recompute() }
        }
    }

    /// Trailing toolbar: the size of each button's slot, the gap between them, and the
    /// extra inset at both ends of the row.
    private static let slot: CGFloat = 30
    private static let slotGap: CGFloat = 6
    private static let slotInset: CGFloat = 6

    /// Filters the list to the tracks whose key mixes with the playing one. Always there,
    /// greyed out without a key, so the toolbar doesn't change from one track to the next.
    private var keyCompatChip: some View {
        let key = player.isActive ? nowPlayingCamelotKey : nil
        return Button {
            filterKeyCompat.toggle()
            recompute(thenScroll: true)
        } label: {
            // A small filled button, sized like the icons next to it (about 22 pt high);
            // the accent colour when the filter is on, as the tag and genre filters do.
            Text(key?.display ?? "–")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 26, minHeight: 22)
                .padding(.horizontal, 5)
                .background(filterKeyCompat ? Color.accentColor : Color(.systemGray4),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .foregroundColor(filterKeyCompat ? .white : (key == nil ? .secondary : .primary))
                // Kill ALL inherited animations on this label so the toolbar
                // rebuild during Menu dismiss never re-animates the color.
                .animation(nil, value: filterKeyCompat)
        }
        // Not the toolbar's text-button style: it pads text buttons on both sides, which
        // set the key apart from the icons.
        .buttonStyle(.pressable)
        .disabled(key == nil)
        .accessibilityLabel(key.map { "Morceaux compatibles avec \($0.display)" } ?? "Filtre de tonalité")
        .accessibilityAddTraits(filterKeyCompat ? .isSelected : [])
    }

    // MARK: – Filter + sort (background thread)

    private func recompute(thenScroll: Bool = false) {
        // Tracks just put in the trash are left out even if `tracks` doesn't know yet.
        let trashed           = Set(PhoneTrash.shared.pending.map(\.id))
        let latest            = versionBox.tracks.isEmpty ? tracks : versionBox.tracks
        let currentTracks     = trashed.isEmpty ? latest : latest.filter { !trashed.contains($0.id) }
        let currentTagFilter  = tagFilter
        let currentPlaylistFilter = playlistFilter
        let placedIDs: Set<String> = currentPlaylistFilter == .all
            ? [] : Set(playlistStore.playlists.flatMap(\.trackIDs))
        let currentKeyCompat  = filterKeyCompat
        let currentPlayingKey = nowPlayingCamelotKey
        let currentGenres     = filterGenres
        let currentFilterTags = filterTags
        let currentMinRating  = filterMinRating
        let currentSearch     = searchText
        let currentSort       = sortOrder
        let currentPlayingID  = player.nowPlayingTrackID
        let isActive          = player.isActive
        let ts                = tagStore

        versionBox.version += 1
        let version = versionBox.version

        DispatchQueue.global(qos: .userInitiated).async {
            var taggedIDs    = Set<String>()
            var trackKeys    = [String: String]()
            var trackBPMs    = [String: Double]()
            var trackRatings = [String: Int]()
            for t in currentTracks {
                let tags = ts.tags(for: t.id)
                if !tags.isEmpty { taggedIDs.insert(t.id) }
                trackKeys[t.id]    = tags.key
                trackBPMs[t.id]    = t.bpm > 0 ? t.bpm : tags.bpm
                trackRatings[t.id] = tags.rating > 0 ? tags.rating : t.libraryRating
            }

            var result = currentTracks

            switch currentTagFilter {
            case .all:      break
            case .tagged:   result = result.filter {  taggedIDs.contains($0.id) }
            case .untagged: result = result.filter { !taggedIDs.contains($0.id) }
            }

            switch currentPlaylistFilter {
            case .all:        break
            case .inPlaylist: result = result.filter {  placedIDs.contains($0.id) }
            case .outside:    result = result.filter { !placedIDs.contains($0.id) }
            }

            if currentKeyCompat, let pk = currentPlayingKey {
                result = result.filter {
                    guard let k = CamelotKey(trackKeys[$0.id] ?? "") else { return false }
                    let c = pk.compatibility(with: k)
                    return c == .perfect || c == .compatible
                }
            }

            if !currentGenres.isEmpty {
                result = result.filter { currentGenres.contains($0.genre) }
            }

            if !currentFilterTags.isEmpty {
                result = result.filter { track in
                    let tt = ts.tags(for: track.id)
                    let active = tt.energy.union(tt.style).union(tt.components).union(tt.situation)
                    return currentFilterTags.isSubset(of: active)
                }
            }

            if currentMinRating > 0 {
                result = result.filter { (trackRatings[$0.id] ?? 0) >= currentMinRating }
            }

            if !currentSearch.isEmpty {
                result = result.filter {
                    $0.title.localizedCaseInsensitiveContains(currentSearch) ||
                    $0.artist.localizedCaseInsensitiveContains(currentSearch)
                }
            }

            switch currentSort {
            case .title:
                result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            case .artist:
                result.sort { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
            case .bpm:
                result.sort {
                    let b0 = trackBPMs[$0.id] ?? 0, b1 = trackBPMs[$1.id] ?? 0
                    guard b0 > 0 else { return false }
                    guard b1 > 0 else { return true }
                    return b0 < b1
                }
            case .rating:
                result.sort { (trackRatings[$0.id] ?? 0) > (trackRatings[$1.id] ?? 0) }
            }

            let shouldScroll = thenScroll && isActive &&
                result.contains(where: { $0.id == currentPlayingID })

            DispatchQueue.main.async {
                guard self.versionBox.version == version else { return }
                // withAnimation(.none) overrides any inherited animation context
                // (e.g. the Menu dismiss spring) so the toolbar — including the key
                // filter button — doesn't get caught in an unexpected re-animation.
                withAnimation(.none) {
                    self.cachedSorted = result
                }
                if shouldScroll { self.scrollTrigger += 1 }
                // Disable tracking briefly so the initial layout / auto-scroll
                // doesn't accidentally trigger the BPM indicator.
                self.bpmTrackingEnabled = false
                self.lastShownDecade = -1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    self.bpmTrackingEnabled = true
                }
            }
        }
    }

    private func showBPMLabel(_ label: String) {
        bpmHideWork?.cancel()
        // Update text immediately — no fade flicker when crossing a decade boundary.
        // Only animate the fade-in when the pill wasn't already showing.
        bpmLabel = label
        if !bpmLabelVisible {
            withAnimation(.easeInOut(duration: 0.18)) { bpmLabelVisible = true }
        }
        let work = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.3)) { bpmLabelVisible = false }
        }
        bpmHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func sortIcon(for order: TrackSortOrder) -> String {
        switch order {
        case .title:  return "textformat"
        case .artist: return "person"
        case .bpm:    return "metronome"
        case .rating: return "star"
        }
    }
}

// MARK: – Tag multi-filter button

struct TagMultiFilterButton: View {
    @Binding var selected: Set<String>
    let onChanged: () -> Void
    @State private var showSheet = false

    var body: some View {
        Button { showSheet = true } label: {
            Image(systemName: selected.isEmpty ? "tag" : "tag.fill")
                .foregroundColor(selected.isEmpty ? .primary : .accentColor)
        }
        .sheet(isPresented: $showSheet) {
            TagMultiFilterSheet(selected: $selected, onChanged: onChanged)
        }
    }
}

// MARK: – Tag multi-filter sheet

struct TagMultiFilterSheet: View {
    @Binding var selected: Set<String>
    let onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var tagDefs = TagDefinitions.shared

    var body: some View {
        NavigationView {
            List {
                ForEach(tagDefs.categories) { category in
                    Section(category.name) {
                        ForEach(category.tags, id: \.self) { tag in
                            Button {
                                if selected.contains(tag) { selected.remove(tag) }
                                else                      { selected.insert(tag) }
                                onChanged()
                            } label: {
                                HStack {
                                    Text(tag).foregroundColor(.primary)
                                    Spacer()
                                    if selected.contains(tag) {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.accentColor)
                                            .font(.system(size: 14, weight: .semibold))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Filter by Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !selected.isEmpty {
                        Button("Reset") { selected.removeAll(); onChanged() }
                            .foregroundColor(.accentColor)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: – Genre filter button

struct GenreFilterButton: View {
    let genres: [String]
    @Binding var selected: Set<String>
    let onChanged: () -> Void
    @State private var showPopover = false

    var body: some View {
        Button { showPopover = true } label: {
            Image(systemName: selected.isEmpty
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
                .foregroundColor(selected.isEmpty ? .primary : .accentColor)
        }
        .popover(isPresented: $showPopover) {
            GenreFilterSheet(genres: genres, selected: $selected, onChanged: onChanged)
        }
    }
}

// MARK: – Genre filter popover

struct GenreFilterSheet: View {
    let genres: [String]
    @Binding var selected: Set<String>
    let onChanged: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Genres").font(.headline)
                Spacer()
                if !selected.isEmpty {
                    Button("Reset") { selected.removeAll(); onChanged() }
                        .font(.subheadline).foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(genres, id: \.self) { genre in
                        Button {
                            if selected.contains(genre) { selected.remove(genre) }
                            else                        { selected.insert(genre) }
                            onChanged()
                        } label: {
                            HStack {
                                Text(genre).foregroundColor(.primary)
                                Spacer()
                                if selected.contains(genre) {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.accentColor)
                                        .font(.system(size: 14, weight: .semibold))
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 11)
                        }
                        Divider().padding(.leading, 16)
                    }
                }
            }
        }
        .frame(width: 260)
        .frame(maxHeight: 380)
        .presentationCompactAdaptation(.popover)
    }
}

// MARK: – Shuffle

/// First row of a track list: plays the list as shown (filters included) in a random order.
/// It scrolls away with the list rather than taking room in a toolbar that's already full.
private struct ShuffleRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Lecture aléatoire", systemImage: "shuffle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Joue cette liste dans un ordre au hasard")
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
    }
}

// MARK: – All Tracks tab root

struct TrackListView: View {
    @ObservedObject private var library = MusicLibrary.shared

    var body: some View {
        NavigationView {
            Group {
                switch library.authStatus {
                case .notDetermined:       permissionView
                case .denied, .restricted: deniedView
                case .authorized:
                    if library.isLoading { ProgressView("Loading library…") }
                    else                 { TrackListContent(tracks: library.tracks, title: "", showChallenge: true) }
                @unknown default:          EmptyView()
                }
            }
        }
        .onAppear { library.checkAndLoad() }
    }

    var permissionView: some View {
        VStack(spacing: 24) {
            Image(systemName: "music.note.list").font(.system(size: 64)).foregroundColor(.accentColor)
            Text("TagSync needs access to your music library.")
                .multilineTextAlignment(.center).foregroundColor(.secondary).padding(.horizontal)
            Button("Grant Access") { library.requestAccess() }.buttonStyle(.borderedProminent)
        }.padding()
    }

    var deniedView: some View {
        VStack(spacing: 24) {
            Image(systemName: "lock.slash").font(.system(size: 64)).foregroundColor(.orange)
            Text("Music library access denied.\nSettings > Privacy > Media & Apple Music.")
                .multilineTextAlignment(.center).foregroundColor(.secondary).padding(.horizontal)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }.buttonStyle(.borderedProminent)
        }.padding()
    }
}

// MARK: – Library warning button

struct LibraryWarningButton: View {
    @ObservedObject private var library = MusicLibrary.shared
    @State private var showSheet = false

    var body: some View {
        if !library.warnings.isEmpty {
            Button { showSheet = true } label: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            }
            .sheet(isPresented: $showSheet) { LibraryWarningSheet() }
        }
    }
}

struct LibraryWarningSheet: View {
    @ObservedObject private var library = MusicLibrary.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List(library.warnings) { warning in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: warning.iconName)
                        .foregroundColor(.orange).font(.title3).frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(warning.headline).font(.body)
                        Text(warning.detail).font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.plain)
            .navigationTitle("\(library.warnings.count) Warning\(library.warnings.count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: – View modifier helper

extension View {
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}

/// The sync button at the top right, with a blue dot while the phone holds edits Rekordbox
/// doesn't have yet (tags, rating, genre, label, tracks put in the trash). Its own view, so the
/// track list doesn't redraw at every tag edit.
private struct SyncToolbarButton: View {
    let slot: CGFloat
    let action: () -> Void
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var trash = PhoneTrash.shared
    @ObservedObject private var library = MusicLibrary.shared

    private var hasPending: Bool {
        !trash.pending.isEmpty || tagStore.hasBridgeChanges(tracks: library.tracks)
    }

    var body: some View {
        let pending = hasPending
        Button(action: action) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .frame(width: slot, height: slot)
                .overlay(alignment: .topTrailing) {
                    if pending {
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 8, height: 8)
                            // A thin ring of the bar's colour keeps the dot apart from the arrows.
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                            .offset(x: 1, y: 1)
                    }
                }
        }
        .accessibilityLabel("Synchroniser avec Rekordbox")
        .accessibilityValue(pending ? "Modifications à envoyer" : "")
    }
}
