import SwiftUI

// MARK: – Right panel: Infos / Suggestions, picked from an icon column (like Rekordbox)

enum PanelTab: String, CaseIterable, Identifiable {
    case info, suggestions, queue
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .info: "info.circle"
        case .suggestions: "point.3.connected.trianglepath.dotted"
        case .queue: "list.bullet"
        }
    }
    var title: String {
        switch self {
        case .info: "Infos"
        case .suggestions: "BPM + clé"
        case .queue: "À suivre"
        }
    }
    /// Opens the right panel on this tab, or closes it if it already shows it.
    @MainActor func toggle() {
        guard !Library.shared.showSettings else { return }
        let d = UserDefaults.standard
        let shown = d.object(forKey: "showInspector") as? Bool ?? true
        withAnimation(.easeInOut(duration: 0.2)) {
            if shown && (d.string(forKey: "panelTab") ?? "info") == rawValue {
                d.set(false, forKey: "showInspector")
            } else {
                d.set(rawValue, forKey: "panelTab")
                d.set(true, forKey: "showInspector")
            }
        }
    }
    /// With ⌘: Infos, Matching, Next. (⌘M takes over macOS's Minimise, on purpose.)
    var shortcut: Character {
        switch self {
        case .info: "i"
        case .suggestions: "m"
        case .queue: "n"
        }
    }
}

/// What a tab of the right panel shows when it has no track. Icon, title and text each have a
/// fixed place, so nothing moves when you go from one tab to another.
struct PanelPlaceholder: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
                .frame(height: 48)
            Text(title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 26)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(height: 54, alignment: .top)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// « Présentation » menu: one item per tab of the right panel, same effect as its icon.
struct PanelCommands: View {
    var body: some View {
        ForEach(PanelTab.allCases) { t in
            Button(t.title) { t.toggle() }
            .keyboardShortcut(KeyEquivalent(t.shortcut), modifiers: .command)
        }
    }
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
                    case .queue: QueueView(selection: $selection)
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
                            .background(open && tab == t ? Theme.accent.opacity(0.85) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(open && tab == t ? .white : .secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(t.title) (⌘\(t.shortcut.uppercased()))")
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
    /// While you go through the list (↑ / ↓ or clicks), it stays built around the track you started
    /// from: otherwise each track played would become the new reference and the list would reshuffle.
    @State private var browsing: Track?
    /// Where ↑ / ↓ are in the list (its own, the shared selection can be put back by the library table).
    @State private var cursor: Track.ID?
    @FocusState private var focused: Bool
    var keyboard = KeyboardFocus.shared

    /// Follows the track playing (like Rekordbox's master deck), else the selected one.
    private var reference: Track? {
        if let pinned { return pinned }
        if let browsing { return browsing }
        if let p = player.current { return p }
        return selection.count == 1 ? selection.first.flatMap { library.byId[$0] } : nil
    }

    var body: some View {
        content
            .onChange(of: keyboard.target) { _, t in if t == .table { browsing = nil; cursor = nil } }
    }

    @ViewBuilder private var content: some View {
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
                    ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(list, id: \.track.id) { item in
                                SuggestionRow(track: item.track, reference: ref,
                                              isPlaying: player.current?.id == item.track.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        focused = true                  // ↑ / ↓ then move in this list
                                        if pinned == nil, browsing == nil { browsing = ref }
                                        cursor = item.track.id
                                        keyboard.target = .suggestions
                                        selection = [item.track.id]     // so Infos shows it too
                                        guard item.track.playable else { return }
                                        player.play(item.track, in: list.map(\.track))
                                    }
                                    .draggable(item.track.id)
                                    .contextMenu { QueueMenuItems(track: item.track) }
                                    .id(item.track.id)
                                Divider().padding(.leading, 58)
                            }
                        }
                    }
                    .focusable()
                    .focused($focused)
                    .focusEffectDisabled()
                    // ↑ / ↓: previous / next suggestion, selected and played like a click.
                    .onKeyPress(.downArrow) { step(1, in: list.map(\.track), scroller) }
                    .onKeyPress(.upArrow) { step(-1, in: list.map(\.track), scroller) }
                    .onChange(of: focused) { _, f in if f { keyboard.target = .suggestions } }
                    .onChange(of: keyboard.request) { _, _ in
                        if keyboard.target == .suggestions { focused = true }
                    }
                    .overlay {
                        // Shows where the arrow keys go.
                        if focused {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Theme.accent.opacity(0.6), lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    }
                }
            }
        } else {
            PanelPlaceholder(icon: PanelTab.suggestions.icon, title: "Rien en lecture",
                             text: "Lance ou sélectionne un morceau pour voir ceux qui s'enchaînent bien avec.")
        }
    }

    private func step(_ delta: Int, in tracks: [Track], _ scroller: ScrollViewProxy) -> KeyPress.Result {
        guard !tracks.isEmpty else { return .ignored }
        if pinned == nil, browsing == nil { browsing = reference }
        let currentId = cursor ?? player.current?.id
        let i = currentId.flatMap { id in tracks.firstIndex { $0.id == id } }
        let next = i.map { min(max($0 + delta, 0), tracks.count - 1) } ?? (delta > 0 ? 0 : tracks.count - 1)
        let t = tracks[next]
        cursor = t.id
        selection = [t.id]
        if t.playable { player.play(t, in: tracks) }
        withAnimation(.easeOut(duration: 0.15)) { scroller.scrollTo(t.id) }
        return .handled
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
            Button { pinned = pinned == nil ? ref : nil; browsing = nil } label: {
                Image(systemName: pinned == nil ? "lock.open" : "lock.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(pinned == nil ? Color.secondary : Theme.accent)
            .help(pinned == nil ? "Verrouiller ce morceau comme référence (la liste ne suit plus la lecture)"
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
                    .foregroundStyle(isPlaying ? Theme.accent : track.playable ? .primary : .secondary)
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
        .background(isPlaying ? Theme.accent.opacity(0.12) : .clear)
        .help([track.genre, track.tagsText].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

