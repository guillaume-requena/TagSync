import SwiftUI

// MARK: – Data model

private struct ChangesSummary {
    struct TrackChange: Identifiable {
        let id: String  // track.id
        let track: Track
        let phoneTagsAdded: [String]   // tags in sets but NOT in rekordboxTags
        let rbTagsRemoved: [String]    // in rekordboxTags but NOT in any set
        let hasRatingChange: Bool
        let genreOverride: String      // empty if not overridden
    }
    let trackChanges: [TrackChange]     // only tracks that have at least one change
    let phoneTagsByCategory: [(name: String, tags: [(tag: String, trackCount: Int)])]
    let iphonePlaylistCount: Int
    let iphonePlaylists: [Playlist]
}

// MARK: – Main view

struct ChangesView: View {
    @ObservedObject private var tagStore      = TagStore.shared
    @ObservedObject private var library       = MusicLibrary.shared
    @ObservedObject private var playlistStore = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var summary: ChangesSummary? = nil

    var body: some View {
        NavigationView {
            Group {
                if let s = summary {
                    content(s)
                } else {
                    ProgressView("Computing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("iPhone Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { compute() }
    }

    @ViewBuilder
    private func content(_ s: ChangesSummary) -> some View {
        if s.trackChanges.isEmpty && s.iphonePlaylists.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 52))
                    .foregroundColor(.secondary.opacity(0.4))
                Text("No iPhone changes yet")
                    .font(.title3.bold())
                Text("Tags and edits you make here will appear in this summary.")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                // ── Overview ────────────────────────────────────────────────
                Section("Overview") {
                    statRow("Tracks modified",  value: s.trackChanges.count,    icon: "music.note",          color: .accentColor)
                    statRow("Tags added",       value: s.trackChanges.reduce(0) { $0 + $1.phoneTagsAdded.count }, icon: "tag.fill", color: .green)
                    statRow("RB tags removed",  value: s.trackChanges.reduce(0) { $0 + $1.rbTagsRemoved.count }, icon: "minus.circle", color: .orange)
                    statRow("Genre overrides",  value: s.trackChanges.filter { !$0.genreOverride.isEmpty }.count, icon: "guitars", color: .purple)
                    statRow("iPhone playlists", value: s.iphonePlaylistCount,   icon: "music.note.list",     color: .teal)
                }

                // ── Phone-added tags summary ─────────────────────────────────
                if !s.phoneTagsByCategory.isEmpty {
                    Section("Tags added on iPhone") {
                        ForEach(s.phoneTagsByCategory, id: \.name) { cat in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(cat.name.uppercased())
                                    .font(.caption.bold())
                                    .foregroundColor(.secondary)
                                    .tracking(0.8)
                                FlowLayout(spacing: 6) {
                                    ForEach(cat.tags, id: \.tag) { item in
                                        HStack(spacing: 3) {
                                            Text(item.tag)
                                            Text("×\(item.trackCount)")
                                                .foregroundColor(.accentColor.opacity(0.6))
                                        }
                                        .font(.caption)
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.1))
                                        .foregroundColor(.accentColor)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                // ── Modified tracks ──────────────────────────────────────────
                if !s.trackChanges.isEmpty {
                    Section("Modified tracks (\(s.trackChanges.count))") {
                        ForEach(s.trackChanges) { change in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(change.track.title)
                                    .font(.body)
                                Text(change.track.artist)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                // Changes chips
                                FlowLayout(spacing: 4) {
                                    ForEach(Array(change.phoneTagsAdded.enumerated()), id: \.offset) { _, tag in
                                        changeChip("+ \(tag)", color: .green)
                                    }
                                    ForEach(Array(change.rbTagsRemoved.enumerated()), id: \.offset) { _, tag in
                                        changeChip("− \(tag)", color: .orange)
                                    }
                                    if change.hasRatingChange {
                                        changeChip("★ Rating", color: .yellow)
                                    }
                                    if !change.genreOverride.isEmpty {
                                        changeChip("Genre: \(change.genreOverride)", color: .purple)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                // ── iPhone playlists ─────────────────────────────────────────
                if !s.iphonePlaylists.isEmpty {
                    Section("iPhone playlists") {
                        ForEach(s.iphonePlaylists) { pl in
                            HStack {
                                Image(systemName: "music.note.list")
                                    .foregroundColor(.green)
                                Text(pl.name)
                                Spacer()
                                Text("\(playlistStore.tracks(in: pl).count) tracks")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func statRow(_ label: String, value: Int, icon: String, color: Color) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(color)
                .frame(width: 24)
            Text(label)
            Spacer()
            Text("\(value)")
                .font(.body.bold())
                .foregroundColor(value > 0 ? color : .secondary)
        }
    }

    private func changeChip(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.caption2)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(color.opacity(0.12))
            .foregroundColor(color)
            .clipShape(Capsule())
    }

    // MARK: – Computation

    private func compute() {
        let tracks = library.tracks
        let ts     = tagStore
        let ps     = playlistStore

        DispatchQueue.global(qos: .userInitiated).async {
            let catOrder: [(id: String, name: String)] = [
                ("energy", "Energy"), ("style", "Style"),
                ("components", "Components"), ("situation", "Situation")
            ]

            var trackChanges: [ChangesSummary.TrackChange] = []
            // phoneTagsByCategory[catID][tag] = trackCount
            var catTagCounts: [String: [String: Int]] = [:]

            for track in tracks {
                let tags = ts.tags(for: track.id)

                // Tags added on phone: in category sets, NOT in rekordboxTags
                var phoneAdded: [String] = []
                var seenPhoneAdded: Set<String> = []
                for catID in ["energy", "style", "components", "situation"] {
                    let inCat = tags[catID].filter { !tags.rekordboxTags.contains($0) }
                    for tag in inCat.sorted() {
                        catTagCounts[catID, default: [:]][tag, default: 0] += 1
                        if seenPhoneAdded.insert(tag).inserted { phoneAdded.append(tag) }
                    }
                }

                // Tags removed from RB: in rekordboxTags but NOT in any category set
                let allActive = tags.energy.union(tags.style).union(tags.components).union(tags.situation)
                // plus Rekordbox tags removed on the phone and waiting for the Wi-Fi bridge.
                let pendingRemoved = tags.removedRekordboxTags.values.reduce(into: Set<String>()) { $0.formUnion($1) }
                let rbRemoved = tags.rekordboxTags.filter { !allActive.contains($0) }
                    .union(pendingRemoved).sorted()

                // Only flag rating when it differs from both the Music library and Rekordbox
                let hasRating = tags.rating > 0 && tags.rating != track.libraryRating
                    && tags.rating != tags.rekordboxRating
                // Only flag genre override when it differs from the track's genre and Rekordbox's
                let genreChange = tags.genreOverride.isEmpty || tags.genreOverride == track.genre
                    || tags.genreOverride == tags.rekordboxGenre
                    ? "" : tags.genreOverride

                guard !phoneAdded.isEmpty || !rbRemoved.isEmpty || hasRating || !genreChange.isEmpty
                else { continue }

                trackChanges.append(.init(
                    id:             track.id,
                    track:          track,
                    phoneTagsAdded: phoneAdded,
                    rbTagsRemoved:  rbRemoved,
                    hasRatingChange: hasRating,
                    genreOverride:  genreChange
                ))
            }

            trackChanges.sort { $0.track.title.localizedCaseInsensitiveCompare($1.track.title) == .orderedAscending }

            // Build per-category tag lists sorted by count desc
            let phoneTagsByCat: [(name: String, tags: [(tag: String, trackCount: Int)])] =
                catOrder.compactMap { cat in
                    guard let tagMap = catTagCounts[cat.id], !tagMap.isEmpty else { return nil }
                    let sorted = tagMap.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                        .map { (tag: $0.key, trackCount: $0.value) }
                    return (name: cat.name, tags: sorted)
                }

            let iphonePlaylists = ps.playlists.filter { !$0.isFromRekordbox }

            let result = ChangesSummary(
                trackChanges:        trackChanges,
                phoneTagsByCategory: phoneTagsByCat,
                iphonePlaylistCount: iphonePlaylists.count,
                iphonePlaylists:     iphonePlaylists
            )

            DispatchQueue.main.async { self.summary = result }
        }
    }
}

// MARK: – Simple flow layout for chips

private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = makeRows(proposal: proposal, subviews: subviews)
        let height = rows.map { row in row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0 }
            .reduce(0) { $0 + $1 + spacing } - spacing
        return CGSize(width: proposal.width ?? 0, height: max(height, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = makeRows(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews)
        var y = bounds.minY
        for row in rows {
            let rowHeight = row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            var x = bounds.minX
            for subview in row {
                let size = subview.sizeThatFits(.unspecified)
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowHeight + spacing
        }
    }

    private func makeRows(proposal: ProposedViewSize, subviews: Subviews) -> [[LayoutSubview]] {
        let maxWidth = proposal.width ?? .infinity
        var rows: [[LayoutSubview]] = [[]]
        var rowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, !rows[rows.count - 1].isEmpty {
                rows.append([])
                rowWidth = 0
            }
            rows[rows.count - 1].append(subview)
            rowWidth += size.width + spacing
        }
        return rows
    }
}
