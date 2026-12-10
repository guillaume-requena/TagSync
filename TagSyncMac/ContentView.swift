import SwiftUI

struct ContentView: View {
    @Bindable var library = Library.shared
    @State private var selection: Set<Track.ID> = []
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("displayMode") private var mode: DisplayMode = .list
    var theme = Theme.shared
    var player = Player.shared

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 230)
        } detail: {
            // The player sits under the content, not over it, so nothing (graph dots) hides behind it.
            // It lives in the detail column so the sidebar keeps the system's floating look.
            VStack(spacing: 0) {
            HStack(spacing: 0) {
            if library.source == .challenge {
                // Défi: the whole width, no filters or side panel, so nothing distracts from tagging.
                if library.loadedOnce { ChallengeView() }
                else { ProgressView("Lecture de la bibliothèque Rekordbox…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
            // Artistes / Albums / Genres / Labels: their list first, then the tracks of the one picked.
            if case .browse(let kind) = library.source {
                BrowseColumn(kind: kind)
                    .frame(width: 250)
                Divider()
            }
            VStack(spacing: 0) {
                FilterBar()
                Divider()
                if let error = library.errorMessage, !library.loadedOnce {
                    ContentUnavailableView {
                        if BridgeInstaller.runsFromTemporaryCopy {
                            Label("Installe TagSync dans Applications", systemImage: "folder")
                        } else if BridgeInstaller.rekordboxFound {
                            Label("Pont TagSync injoignable", systemImage: "exclamationmark.triangle")
                        } else {
                            Label("Rekordbox introuvable", systemImage: "externaldrive.badge.questionmark")
                        }
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Réessayer") { Task { await library.refresh() } }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !library.loadedOnce {
                    ProgressView("Lecture de la bibliothèque Rekordbox…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if case .browse(let kind) = library.source, library.browseSelection[kind] == nil {
                    ContentUnavailableView("Choisis dans la liste", systemImage: kind.icon,
                                           description: Text("Ses morceaux s'afficheront ici."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if library.visibleTracks.isEmpty, case let hidden = library.sourceTracks.count, hidden > 0 {
                    // Tracks exist here but the filters (often « Compatible » from the playing track) hide them all.
                    ContentUnavailableView {
                        Label("Masqué par les filtres", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("\(hidden) morceau\(hidden > 1 ? "x" : "") ici, aucun ne correspond aux filtres actifs.")
                    } actions: {
                        Button("Effacer les filtres") { library.clearFilters() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if mode == .list {
                    TrackTableView(selection: $selection)
                } else {
                    GraphView(mode: mode, selection: $selection)
                }
            }
            // Own panel rather than .inspector: the toolbar keeps its layout when it opens/closes.
            // The icon column stays; the panel itself opens and closes (click its active icon).
            Divider()
            RightPanel(selection: $selection)
                .frame(width: showInspector ? 320 : 40)
                .themeBackground(theme.current.panel)
            }
            }
            // No player until something plays: the bar slides in with the first track.
            if player.current != nil, library.source != .challenge {
                PlayerBar()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            }
            .animation(.easeInOut(duration: 0.25), value: player.current == nil)
            .themeBackground(theme.current.content)
            .toolbarBackground(theme.current.content ?? .clear, for: .windowToolbar)
            .toolbarBackgroundVisibility(theme.current.content == nil ? .automatic : .visible, for: .windowToolbar)
            .navigationTitle(library.sourceTitle)
            .navigationSubtitle(subtitle)
            .searchable(text: $library.search, placement: .toolbar, prompt: "Titre, artiste, label, tag…")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Affichage", selection: $mode) {
                        ForEach(DisplayMode.allCases) { m in
                            Label(m.title, systemImage: m.icon).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .help("Liste, graphe BPM × clé, ou carte des tags")
                    .padding(.horizontal, 4).padding(.vertical, 3)
                    .glassEffect(.regular, in: Capsule())
                    .windowCentered()
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItemGroup {
                    SyncStatusButton()
                    Button { Task { await library.refresh() } } label: {
                        Label("Recharger", systemImage: "arrow.clockwise")
                    }
                    .help("Relire la bibliothèque Rekordbox")
                }
            }
        }
        .onAppear { KeyboardFocus.shared.install() }
        .task {
            // Don't start with the cursor blinking in the BPM "min" field (first text field of the window).
            try? await Task.sleep(for: .milliseconds(200))
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .onChange(of: library.source) { _, _ in selection = [] }
        // Infos follows the music: when another track starts, it becomes the selection
        // (you can still click any other track to look at it).
        .onChange(of: Player.shared.current?.id) { _, id in
            if let id { selection = [id] }
        }
        .sheet(isPresented: $library.showSettings) { SettingsView() }
        .preferredColorScheme(theme.current.colorScheme)
        .background(WindowTint(color: theme.current.content, scheme: theme.current.colorScheme))
        .tint(theme.current.accent)
        .frame(minWidth: 1020, minHeight: 540)   // narrower: toolbar buttons fall into the » menu
    }

    private var subtitle: String {
        guard let p = library.currentPlaylist else { return "" }
        if library.isEditable(p) { return p.pending ? "Set · en attente d'écriture dans Rekordbox" : "Set" }
        if p.folderPath.hasPrefix("usb:") {
            let key = String(p.folderPath.dropFirst(4).prefix { $0 != "/" })
            return "Playlist de la clé \(key) · lecture seule"
        }
        return "Playlist Rekordbox · lecture seule"
    }
}

/// Toolbar indicator: is everything written to Rekordbox yet?
struct SyncStatusButton: View {
    var library = Library.shared
    @State private var showPopover = false

    var body: some View {
        Button { showPopover.toggle() } label: {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(color)
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            SyncStatusPanel().padding().frame(width: 300)
        }
    }

    private var pending: Int { library.status?.pendingChanges ?? 0 }
    private var conflicts: Int { library.status?.conflicts ?? 0 }
    private var title: String {
        guard library.status != nil else { return "Pont arrêté" }
        if conflicts > 0 { return "\(conflicts) conflit\(conflicts > 1 ? "s" : "")" }
        return pending == 0 ? "À jour" : "\(pending) en attente"
    }
    private var icon: String {
        guard library.status != nil else { return "bolt.horizontal.circle" }
        if conflicts > 0 { return "exclamationmark.triangle.fill" }
        return pending == 0 ? "checkmark.circle" : "clock.arrow.circlepath"
    }
    private var color: Color {
        guard library.status != nil else { return .secondary }
        if conflicts > 0 { return .red }
        return pending == 0 ? .green : .orange
    }
}

// MARK: – Centre a toolbar item on the window

extension View {
    /// Pads the toolbar item on one side so this view sits in the middle of the window
    /// (macOS only centres it between the title and the buttons on the right).
    func windowCentered() -> some View { modifier(WindowCentered()) }
}

private struct WindowCentered: ViewModifier {
    @State private var pad: CGFloat = 0      // > 0: space on the right, pushing the view left
    /// When the window is too narrow, the toolbar can't give the room asked for and the item
    /// would keep jumping: after a few tries we settle on the best spot found for this width.
    @State private var width: CGFloat = 0
    @State private var tries = 0
    @State private var best: (pad: CGFloat, error: CGFloat) = (0, .infinity)
    @State private var noRoomAt: CGFloat?

    func body(content: Content) -> some View {
        content
            .background(CentreProbe(onLost: {
                // Pushed into the toolbar's » menu (window too narrow): give the room back.
                // Don't push it again at this width, or it would keep going in and out.
                if pad != 0 { pad = 0; noRoomAt = width }
                tries = 0; best = (0, .infinity)
            }) { error, windowWidth in
                if windowWidth != width {
                    // Wider than where it didn't fit: it may fit again. Narrower: start from the plain slot.
                    if let n = noRoomAt, windowWidth > n + 20 { noRoomAt = nil }
                    width = windowWidth; tries = 0; best = (pad, .infinity)
                }
                if let n = noRoomAt, windowWidth <= n + 20 { if pad != 0 { pad = 0 }; return }
                if abs(error) < abs(best.error) { best = (pad, error) }
                guard abs(error) >= 1 else { return }
                if tries >= 6 {
                    if pad != best.pad { pad = best.pad; return }
                    // Settled, but the toolbar changed around us (e.g. the sync button's text): try again.
                    guard abs(error - best.error) > 2 else { return }
                    tries = 0; best = (pad, error)
                }
                tries += 1
                // The item stays centred in its slot, so growing it by 2·e on one side moves us by e.
                let next = min(max(pad - 2 * error, -800), 800)
                if abs(next - pad) >= 1 { pad = next }
            })
            .padding(.trailing, max(pad, 0))
            .padding(.leading, max(-pad, 0))
    }
}

private struct CentreProbe: NSViewRepresentable {
    var onLost: () -> Void
    let onError: (CGFloat, CGFloat) -> Void
    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ v: ProbeView, context: Context) { v.onError = onError; v.onLost = onLost }

    final class ProbeView: NSView {
        var onError: ((CGFloat, CGFloat) -> Void)?
        var onLost: (() -> Void)?
        private var timer: Timer?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate()
            timer = nil
            guard window != nil else { onLost?(); return }
            // Toolbar items are moved around without telling their content: check a few times a second.
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.measure() }
            }
        }

        private func measure() {
            guard let window, !isHiddenOrHasHiddenAncestor, bounds.width > 0 else { onLost?(); return }
            // In full screen the toolbar has its own window, as wide as the screen.
            let error = window.frame.width / 2 - convert(bounds, to: nil).midX
            onError?(error.rounded(), window.frame.width)
        }

        deinit { timer?.invalidate() }
    }
}
