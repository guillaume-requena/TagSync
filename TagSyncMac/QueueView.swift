import SwiftUI

/// « À suivre »: the track playing, the tracks you added by hand, then the rest of the list
/// the player is walking through.
struct QueueView: View {
    @Binding var selection: Set<Track.ID>
    var player = Player.shared
    @State private var picked: Set<Place> = []

    /// A row: the track playing, the i-th track you added, or a track further down the list.
    enum Place: Hashable { case now, added(Int), later(String) }

    private func trackId(_ p: Place) -> Track.ID? {
        switch p {
        case .now: player.current?.id
        case .added(let i): player.upNext.indices.contains(i) ? player.upNext[i].id : nil
        case .later(let id): id
        }
    }

    private func play(_ p: Place) {
        switch p {
        case .now: break
        case .added(let i): player.jump(toUpNext: i)
        case .later(let id): player.jump(toList: id)
        }
    }

    @ViewBuilder
    private func menu(for p: Place) -> some View {
        switch p {
        case .now:
            EmptyView()
        case .added(let i):
            Button("Lire maintenant") { play(p) }
            Button("Retirer de la file") { player.removeFromUpNext(at: [i]) }
        case .later(let id):
            Button("Lire maintenant") { play(p) }
            if let t = player.listAfter.first(where: { $0.id == id }) {
                Button("Lire ensuite") { player.playNext(t) }
            }
            Button("Ne pas lire") { player.removeFromList(id) }
        }
    }

    var body: some View {
        let added = player.upNext
        let rest = Array(player.listAfter.prefix(200))
        if player.current == nil && added.isEmpty {
            PanelPlaceholder(icon: PanelTab.queue.icon, title: "Rien en lecture",
                             text: "Lance un morceau, ou clic droit › « Lire ensuite » / « Ajouter à la file ».")
        } else {
            // The list's own selection and double-click (not tap gestures): it highlights like
            // any list, the keyboard moves in it, and VoiceOver reads it. Row tags say which
            // place a track holds, since the same track can be both added and further down.
            List(selection: $picked) {
                if let now = player.current {
                    Section("En lecture") {
                        QueueRow(track: now, isPlaying: true).tag(Place.now)
                    }
                }
                if !added.isEmpty {
                    Section {
                        ForEach(Array(added.enumerated()), id: \.element.id) { i, t in
                            QueueRow(track: t, isPlaying: false).tag(Place.added(i))
                        }
                        .onMove { player.moveUpNext(from: $0, to: $1) }
                        .onDelete { player.removeFromUpNext(at: $0) }
                    } header: {
                        HStack {
                            Text("Ajoutés par toi")
                            Spacer()
                            Button("Effacer") { player.clearUpNext() }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                    }
                }
                if !rest.isEmpty {
                    Section("Puis, dans la liste") {
                        ForEach(rest) { t in
                            QueueRow(track: t, isPlaying: false).tag(Place.later(t.id))
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: Place.self) { places in
                if places.count == 1, let place = places.first { menu(for: place) }
            } primaryAction: { places in
                if let place = places.first { play(place) }
            }
            .onChange(of: picked) { _, places in
                selection = Set(places.compactMap(trackId))
            }
            .listStyle(.inset)
            .help("Double-clic pour écouter · glisser pour réordonner tes ajouts · clic droit pour retirer")
        }
    }
}

private struct QueueRow: View {
    let track: Track
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 8) {
            ArtworkView(track: track, iconSize: 12, corner: 3)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.callout.weight(isPlaying ? .semibold : .regular))
                    .foregroundStyle(isPlaying ? Theme.accent : .primary)
                    .lineLimit(1)
                Text([track.artist, track.bpmText, track.key].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// « Lire ensuite » / « Ajouter à la file », for any track's right-click menu.
struct QueueMenuItems: View {
    let track: Track
    var body: some View {
        Button("Lire ensuite") { Player.shared.playNext(track) }
            .disabled(!track.playable)
        Button("Ajouter à la file") { Player.shared.addToQueue(track) }
            .disabled(!track.playable)
    }
}

/// Which list the keyboard is in: Tab goes from the track list to « BPM + clé » and back.
@MainActor
@Observable
final class KeyboardFocus {
    static let shared = KeyboardFocus()
    enum Target { case table, suggestions }
    var target: Target = .table
    /// Bumped on every Tab so the same target can be asked for twice.
    private(set) var request = 0
    func move(to t: Target) { target = t; request += 1 }

    @ObservationIgnored private var monitor: Any?

    /// The library is an AppKit table, which eats Tab itself (SwiftUI's onKeyPress never sees it),
    /// so Tab is caught for the whole window here instead.
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // macOS gives ⌘M back to Window › Minimize whatever the menus say, so it is caught first.
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "m" {
                MainActor.assumeIsolated { PanelTab.suggestions.toggle() }
                return nil
            }
            guard let self, event.keyCode == 48,                       // Tab (also ⇧Tab)
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  !(event.window?.firstResponder is NSText),          // typing in a field: normal Tab
                  event.window?.attachedSheet == nil, event.window?.sheetParent == nil,
                  UserDefaults.standard.object(forKey: "showInspector") as? Bool ?? true,
                  (UserDefaults.standard.string(forKey: "panelTab") ?? "info") == PanelTab.suggestions.rawValue
            else { return event }
            // Go by what really has the keyboard: a click in the table doesn't always tell SwiftUI.
            let inTable = event.window?.firstResponder is NSTableView
            self.move(to: inTable ? .suggestions : .table)
            return nil
        }
    }
}

