import SwiftUI

struct TrackTableView: View {
    @Bindable var library = Library.shared
    @Bindable var player = Player.shared
    @Binding var selection: Set<Track.ID>
    @AppStorage("playOnSelect") private var playOnSelect = true
    @State private var sortOrder: [KeyPathComparator<Track>] = []
    /// Column order (drag a header) and hidden columns (right-click a header), kept between launches.
    @AppStorage("trackTableColumns") private var columns = TableColumnCustomization<Track>()
    @State private var bulk = BulkChange()
    @State private var toDelete: [String]?
    @FocusState private var focused: Bool
    var keyboard = KeyboardFocus.shared

    private var rows: [Track] {
        let visible = library.visibleTracks
        return sortOrder.isEmpty ? visible : visible.sorted(using: sortOrder)
    }

    private var editablePlaylist: Playlist? {
        library.currentPlaylist.flatMap { library.isEditable($0) ? $0 : nil }
    }

    var body: some View {
        let rows = self.rows
        let generation = bulk.generation(for: rows)
        Table(of: Track.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
            TableColumn("     Titre", value: \.title) { t in
                // The icon in the cell, before the title (its header is moved in to match):
                // inside the row's highlight, and a column just for it left a wide gap.
                HStack(spacing: 4) {
                    // Room kept on every row (titles stay aligned), icon or not.
                    Color.clear.frame(width: 12, height: 1).overlay { rowIcon(t) }
                    Text(t.title).foregroundStyle(t.playable ? .primary : .secondary)
                }
            }
            .width(min: 140, ideal: 240)
            .customizationID("title")
            // The playing icon sits before the title: it stays the first column.
            .disabledCustomizationBehavior([.reorder, .visibility])
            TableColumn("Artiste", value: \.artist).width(min: 100, ideal: 170)
                .customizationID("artist")
            TableColumn("BPM", value: \.bpm) { t in Text(t.bpmText).monospacedDigit() }
                .width(min: 36, ideal: 44)
                .customizationID("bpm")
            TableColumn("Clé", value: \.key) { t in
                KeyBadge(key: t.key,
                         match: player.current.map { Camelot.match(t.key, playing: $0.key) } ?? .none,
                         isPlaying: player.current?.id == t.id)
            }
            .width(min: 34, ideal: 40)
            .customizationID("key")
            TableColumn("Genre", value: \.genre).width(min: 60, ideal: 110)
                .customizationID("genre")
            TableColumn("Label", value: \.label).width(min: 60, ideal: 110)
                .customizationID("label")
            TableColumn("Note", value: \.rating) { t in
                RatingView(rating: t.rating) { library.setRating($0, for: t.id) }
            }
            .width(min: 70, ideal: 76)
            .customizationID("rating")
            TableColumn("Tags", value: \.tagsText) { t in
                Text(t.tagsText).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 80, ideal: 220)
            .customizationID("tags")
            TableColumn("Durée", value: \.duration) { t in
                Text(t.durationText).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 40, ideal: 48)
            .customizationID("duration")
        } rows: {
            ForEach(rows) { t in
                TableRow(t)
                    .draggable(dragPayload(for: t, rows: rows))
                    .dropDestination(for: String.self) { items in
                        guard let p = editablePlaylist, sortOrder.isEmpty else { return }
                        let ids = items.flatMap { $0.split(separator: "\n").map(String.init) }
                        library.move(ids, before: t.id, in: p.id)
                        player.updateQueue(library.visibleTracks)
                    }
            }
        }
        // A fresh table when many rows arrive at once (clearing a search, a big set): inserted
        // into the live table, AppKit measures every new row and builds them all, which froze
        // the app for minutes and kept thousands of rows alive after. Same for a new sort order:
        // reordering thousands of rows in place moves each one (sorting by artist froze the app).
        .id(TableIdentity(generation: generation, sort: sortOrder))
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            contextMenu(for: ids, rows: rows)
        } primaryAction: { ids in
            if let t = rows.first(where: { ids.contains($0.id) }) { player.play(t, in: rows) }
        }
        .onChange(of: selection) { _, new in
            guard playOnSelect, new.count == 1, let id = new.first, player.current?.id != id,
                  let t = rows.first(where: { $0.id == id }), t.playable else { return }
            player.play(t, in: rows)
        }
        .themeBackground(Theme.shared.current.content)
        // System stripes are near-black: on a tinted background they look like holes.
        .scrollEdgeEffectHidden(true, for: .top)
        .alternatingRowBackgrounds(Theme.shared.current.content == nil ? .enabled : .disabled)
        .focused($focused)
        // Tab between this list and « BPM + clé »: see KeyboardFocus.install().
        .onChange(of: focused) { _, f in if f { keyboard.target = .table } }
        .onChange(of: keyboard.request) { _, _ in if keyboard.target == .table { focused = true } }
        .onKeyPress(.space) {
            if player.current == nil, let t = rows.first(where: { selection.contains($0.id) }) {
                player.play(t, in: rows)
            } else {
                player.togglePlay()
            }
            return .handled
        }
        .onKeyPress(characters: .decimalDigits, phases: .down) { press in
            guard let n = Int(press.characters) else { return .ignored }
            player.seek(to: Double(n) / 10)      // 1…9 → 10 %…90 %, 0 → start
            return .handled
        }
        .onKeyPress(.leftArrow) { player.skip(-10); return .handled }
        .onKeyPress(.rightArrow) { player.skip(10); return .handled }
        .onDeleteCommand {
            guard let p = editablePlaylist else { return }
            library.remove(selection, from: p.id)
            selection = []
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(rows) }
        .confirmDelete($toDelete)
        .onChange(of: library.source) { _, _ in sortOrder = [] }
    }

    /// Which track is playing, or a file missing from this Mac (double-click or Entrée plays one).
    @ViewBuilder
    private func rowIcon(_ t: Track) -> some View {
        if player.current?.id == t.id {
            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.system(size: 9))
                // On the selected row's blue, the accent wouldn't show.
                .foregroundStyle(selection.contains(t.id) ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.accent))
        } else if !t.playable {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .help("Fichier absent de ce Mac")
        }
    }

    private func dragPayload(for t: Track, rows: [Track]) -> String {
        let ids = selection.contains(t.id) ? rows.map(\.id).filter(selection.contains) : [t.id]
        return ids.joined(separator: "\n")
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<Track.ID>, rows: [Track]) -> some View {
        let ordered = rows.map(\.id).filter(ids.contains)
        if let t = rows.first(where: { ids.contains($0.id) }) {
            Button("Écouter") { player.play(t, in: rows) }.disabled(!t.playable)
            QueueMenuItems(track: t)
            Button("Afficher les morceaux compatibles (\(t.key))") { library.compatibleKey = t.key }
                .disabled(t.key.isEmpty)
            Divider()
        }
        Menu("Ajouter à un set") {
            Button("Nouveau set…") {
                let p = library.createPlaylist(named: "Nouveau set", with: ordered)
                library.source = .playlist(p.id)
            }
            if !library.setPlaylists.isEmpty { Divider() }
            ForEach(library.setPlaylists) { p in
                Button(p.name) { library.add(ordered, to: p.id) }
            }
        }
        if let p = editablePlaylist {
            Button("Retirer de « \(p.name) »") {
                library.remove(ids, from: p.id)
                selection.subtract(ids)
            }
        }
        Divider()
        Button("Afficher dans le Finder") {
            let urls = ordered.compactMap { library.byId[$0]?.fileURL }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
        Divider()
        Button(ordered.count > 1 ? "Supprimer \(ordered.count) morceaux de la bibliothèque…"
                                 : "Supprimer de la bibliothèque…", role: .destructive) {
            toDelete = ordered
        }
    }

    private func footer(_ rows: [Track]) -> some View {
        HStack(spacing: 12) {
            let total = rows.reduce(0) { $0 + $1.duration }
            Text("\(rows.count) morceau\(rows.count > 1 ? "x" : "") · \(Track.format(seconds: Double(total)))")
            if let p = editablePlaylist {
                if !sortOrder.isEmpty {
                    Button("Garder cet ordre dans le set") {
                        library.setOrder(rows.map(\.id), in: p.id)
                        sortOrder = []
                    }
                    .help("Le glisser-déposer pour réordonner ne marche que dans l'ordre du set")
                } else {
                    Text("Glisse les morceaux pour les réordonner · ⌫ pour retirer")
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Toggle("Écouter à la sélection", isOn: $playOnSelect)
                .toggleStyle(.checkbox)
                .help("Jouer le morceau dès qu'il est sélectionné (flèches ↑ ↓ pour passer en revue)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .themeBar(Theme.shared.current.bar)
    }
}

/// What makes the track table start afresh instead of updating its rows in place.
private struct TableIdentity: Hashable {
    let generation: Int
    let sort: [KeyPathComparator<Track>]
}

struct RatingView: View {
    let rating: Int
    var onSet: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { n in
                // Buttons, not taps: they press, and VoiceOver sees them.
                Button { onSet(n == rating ? 0 : n) } label: {
                    Image(systemName: n <= rating ? "star.fill" : "star")
                        .font(.system(size: 9))
                        .foregroundStyle(n <= rating ? Color.orange : Color.secondary.opacity(0.4))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
        }
        // VoiceOver: one « Note » control, adjusted up and down.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Note")
        .accessibilityValue(rating == 0 ? "aucune" : "\(rating) sur 5")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: onSet(min(5, rating + 1))
            case .decrement: onSet(max(0, rating - 1))
            @unknown default: break
            }
        }
    }
}

/// Bumps a counter when the rows change by a lot, so the table is rebuilt instead of diffed.
private final class BulkChange {
    private var ids: Set<Track.ID> = []
    private var count = 0

    func generation(for rows: [Track]) -> Int {
        let new = Set(rows.map(\.id))
        if new != ids {
            // Many rows coming or going (typing in the search): a fresh table rather than
            // thousands of rows inserted into or removed from the live one, row by row.
            if new.subtracting(ids).count > 100 || ids.subtracting(new).count > 100 { count += 1 }
            ids = new
        }
        return count
    }
}

