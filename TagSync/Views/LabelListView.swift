import SwiftUI

struct LabelListView: View {
    @ObservedObject private var library  = MusicLibrary.shared
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var player   = PlayerController.shared
    @State private var searchText = ""

    private var allLabelsAndTracks: [String: [Track]] {
        library.tracksByEffectiveLabel(tagStore: tagStore)
    }

    private var knownLabels:   [String] { TrackTagView.knownLabels }   // already alphabetical
    private var unknownLabels: [String] {
        let withTracks = Set(allLabelsAndTracks.keys)
        return withTracks.subtracting(knownLabels).sorted()
    }

    private var filteredKnown:   [String] {
        guard !searchText.isEmpty else { return knownLabels }
        return knownLabels.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }
    private var filteredUnknown: [String] {
        guard !searchText.isEmpty else { return unknownLabels }
        return unknownLabels.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        NavigationView {
            Group {
                if library.isLoading {
                    ProgressView("Loading…")
                } else {
                    let byLabel = allLabelsAndTracks
                    List {
                        if !filteredKnown.isEmpty {
                            Section {
                                ForEach(filteredKnown, id: \.self) { label in
                                    labelRow(label: label, byLabel: byLabel, isKnown: true)
                                }
                            }
                        }
                        if !filteredUnknown.isEmpty {
                            Section("Unlisted Label") {
                                ForEach(filteredUnknown, id: \.self) { label in
                                    labelRow(label: label, byLabel: byLabel, isKnown: false)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .searchable(text: $searchText, prompt: "Search labels")
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if player.isActive || ChallengeStore.shared.runsInBackground { MiniPlayerView() }
                    }
                }
            }
            .navigationTitle("Labels")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        library.rescanFileLabels()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func labelRow(label: String, byLabel: [String: [Track]], isKnown: Bool) -> some View {
        let tracks = byLabel[label] ?? []
        if tracks.isEmpty {
            LabelRowView(label: label, trackCount: 0, taggedCount: 0, sampleTrack: nil, isKnown: isKnown)
                .foregroundColor(.secondary)
        } else {
            NavigationLink(destination: LabelDetailView(label: label, tracks: tracks)) {
                LabelRowView(
                    label: label,
                    trackCount: tracks.count,
                    taggedCount: tracks.filter { !tagStore.tags(for: $0.id).isEmpty }.count,
                    sampleTrack: tracks.first,
                    isKnown: isKnown
                )
            }
        }
    }
}

// MARK: – Label row

struct LabelRowView: View {
    let label: String
    let trackCount: Int
    let taggedCount: Int
    let sampleTrack: Track?
    var isKnown: Bool = true

    var body: some View {
        HStack(spacing: 12) {
            LabelArtworkView(labelName: label, size: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.body)
                    .lineLimit(1)
                    .foregroundColor(isKnown ? .primary : .orange)
                if trackCount == 0 {
                    Text("No tracks tagged").font(.caption2).foregroundColor(.secondary)
                } else {
                    Text("\(trackCount) track\(trackCount == 1 ? "" : "s")")
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            Spacer()
            if taggedCount > 0 {
                Text("\(taggedCount) tagged").font(.caption2).foregroundColor(.accentColor)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: – Label detail

struct LabelDetailView: View {
    let label: String
    let tracks: [Track]

    var body: some View {
        TrackListContent(tracks: tracks, title: label, showSearch: false)
    }
}
