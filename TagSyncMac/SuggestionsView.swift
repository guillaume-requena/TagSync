import SwiftUI

// MARK: – Right panel: Infos / Suggestions, picked from an icon column (like Rekordbox)

enum PanelTab: String, CaseIterable, Identifiable {
    case info, suggestions
    var id: String { rawValue }
    var icon: String { self == .info ? "info.circle" : "point.3.connected.trianglepath.dotted" }
    var title: String { self == .info ? "Infos" : "BPM + clé" }
}

struct RightPanel: View {
    @Binding var selection: Set<Track.ID>
    @AppStorage("panelTab") private var tab: PanelTab = .info
    @AppStorage("showInspector") private var open = true

    var body: some View {
        HStack(spacing: 0) {
            if open {
                Group {
                    switch tab {
                    case .info: InspectorView(selection: selection)
                    case .suggestions: SuggestionsView(selection: $selection)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
            }
            VStack(spacing: 6) {
                ForEach(PanelTab.allCases) { t in
                    // Active icon again: close the panel. Another icon: open it on that tab.
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if open && tab == t { open = false } else { tab = t; open = true }
                        }
                    } label: {
                        Image(systemName: t.icon)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 30, height: 30)
                            .background(open && tab == t ? Color.accentColor.opacity(0.85) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(open && tab == t ? .white : .secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.title)
                }
                Spacer()
            }
            .padding(.vertical, 10)
            .frame(width: 40)     // icons centred in their column
        }
    }
}

// MARK: – Suggestions

enum Suggest {
    /// Up to `limit` tracks that mix with `ref`: compatible key, BPM within ±6 % (half/double time
    /// counts), ranked by BPM gap, key match, genre closeness and shared tags.
    static func tracks(for ref: Track, in all: [Track], limit: Int = 20) -> [(track: Track, score: Double)] {
        guard ref.bpm > 0, !ref.key.isEmpty else { return [] }
        let refGenre = words(ref.genre), refTags = tags(ref)
        var seen = Set<String>()
        var out: [(Track, Double)] = []
        for t in all where t.id != ref.id && t.bpm > 0 && !t.key.isEmpty {
            let keyMatch = Camelot.match(t.key, playing: ref.key)
            guard keyMatch != .none else { continue }
            let gap = [1.0, 2.0, 0.5].map { abs(t.bpm * $0 - ref.bpm) / ref.bpm }.min()!
            guard gap <= 0.06 else { continue }
            let dedupe = "\(t.title.lowercased())|\(t.artist.lowercased())"
            guard dedupe != "\(ref.title.lowercased())|\(ref.artist.lowercased())", seen.insert(dedupe).inserted
            else { continue }

            let g = words(t.genre)
            let genreDist: Double = refGenre.isEmpty || g.isEmpty ? 0.5 : 1 - jaccard(refGenre, g)
            let tg = tags(t)
            let tagSim = refTags.isEmpty || tg.isEmpty ? 0 : jaccard(refTags, tg)
            let score = gap / 0.06 * 0.45 + (keyMatch == .perfect ? 0 : 0.35) + genreDist * 0.5 - tagSim * 0.5
            out.append((t, score))
        }
        return out.sorted { $0.1 < $1.1 }.prefix(limit).map { (track: $0.0, score: $0.1) }
    }

    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }
    private static func tags(_ t: Track) -> Set<String> {
        Set((t.energy + t.style + t.components + t.situation).map { $0.lowercased() })
    }
    private static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        Double(a.intersection(b).count) / Double(max(a.union(b).count, 1))
    }
}

struct SuggestionsView: View {
    @Binding var selection: Set<Track.ID>
    var library = Library.shared
    var player = Player.shared
    @State private var pinned: Track?

    /// Follows the track playing (like Rekordbox's master deck), else the selected one.
    private var reference: Track? {
        if let pinned { return pinned }
        if let p = player.current { return p }
        return selection.count == 1 ? selection.first.flatMap { library.byId[$0] } : nil
    }

    var body: some View {
        if let ref = reference {
            let list = Suggest.tracks(for: ref, in: library.tracks)
            VStack(spacing: 0) {
                header(ref)
                Divider()
                if list.isEmpty {
                    ContentUnavailableView("Aucun morceau compatible",
                                           systemImage: "point.3.connected.trianglepath.dotted",
                                           description: Text(ref.bpm > 0 && !ref.key.isEmpty
                                                             ? "Rien à ±6 % de BPM dans une clé compatible."
                                                             : "Ce morceau n'a pas de BPM ou de clé."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(list, id: \.track.id) { item in
                                SuggestionRow(track: item.track, reference: ref,
                                              isPlaying: player.current?.id == item.track.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selection = [item.track.id]     // so Infos shows it too
                                        guard item.track.playable else { return }
                                        player.play(item.track, in: list.map(\.track))
                                    }
                                    .draggable(item.track.id)
                                Divider().padding(.leading, 58)
                            }
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView("Rien en lecture", systemImage: "point.3.connected.trianglepath.dotted",
                                   description: Text("Lance ou sélectionne un morceau pour voir ceux qui s'enchaînent bien avec."))
        }
    }

    private func header(_ ref: Track) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Avec").font(.caption2).foregroundStyle(.secondary)
                Text(ref.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text([ref.bpmText, ref.key, ref.genre].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { pinned = pinned == nil ? ref : nil } label: {
                Image(systemName: pinned == nil ? "pin" : "pin.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(pinned == nil ? Color.secondary : Color.accentColor)
            .help(pinned == nil ? "Garder ce morceau comme référence (la liste ne suit plus la lecture)"
                                : "Suivre à nouveau le morceau en lecture")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

struct SuggestionRow: View {
    let track: Track
    let reference: Track
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 8) {
            ArtworkView(track: track, iconSize: 14, corner: 3)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.callout.weight(isPlaying ? .semibold : .regular))
                    .foregroundStyle(isPlaying ? Color.accentColor : track.playable ? .primary : .secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(track.artist).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(track.bpm.formatted(.number.precision(.fractionLength(2))))
                        .monospacedDigit()
                        .foregroundStyle(abs(track.bpm - reference.bpm) < 0.5 ? .primary : .secondary)
                    KeyBadge(key: track.key, match: Camelot.match(track.key, playing: reference.key))
                        .frame(minWidth: 30, alignment: .trailing)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isPlaying ? Color.accentColor.opacity(0.12) : .clear)
        .help([track.genre, track.tagsText].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}
