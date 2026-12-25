import SwiftUI

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            if library.source == .trash {
                // Corbeille: its own list, without filters or side panel.
                TrashView().toolbarCentreArea()
            } else if library.source == .challenge {
                // Défi: the whole width, no filters or side panel, so nothing distracts from tagging.
                if library.loadedOnce { ChallengeView().toolbarCentreArea() }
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
            .toolbarCentreArea()
            // Own panel rather than .inspector: the toolbar keeps its layout when it opens/closes.
            // The icon column stays; the panel itself opens and closes (click its active icon).
            Divider()
            RightPanel(selection: $selection)
                .frame(width: showInspector ? 320 : 40)
                .themeBackground(theme.current.panel)
            }
            }
            // No player until something plays: the bar slides in with the first track.
            // In Défi only a session playing its own track hides it (the session shows the track);
            // otherwise what plays stays in sight and in hand.
            if let playing = player.current,
               !(library.source == .challenge && Challenge.shared.session?.ids.contains(playing.id) == true) {
                PlayerBar()
                    // Reduce Motion: a fade, no slide.
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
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
    /// Shows this toolbar item over the middle of the area marked `toolbarCentreArea()` (the
    /// track list: it follows the sidebar and the side panel opening and closing), or of the
    /// window. macOS centres it between the title and the buttons on the right, so it is shifted
    /// by the difference. The shift is drawn only (an offset): the toolbar's layout doesn't
    /// change, so a single measure places it.
    func windowCentered() -> some View { modifier(WindowCentered()) }

    /// The area the centred toolbar item sits over.
    func toolbarCentreArea() -> some View { background(CentreArea()) }
}

/// Marks the area to centre on; the toolbar item reads where it is on screen.
private struct CentreArea: NSViewRepresentable {
    @MainActor static weak var current: NSView?
    static let moved = Notification.Name("TagSyncCentreAreaMoved")
    func makeNSView(context: Context) -> AreaView { let v = AreaView(); Self.current = v; return v }
    func updateNSView(_ v: AreaView, context: Context) { Self.current = v }

    /// Tells the toolbar item at once when the area resizes (sidebar folding, panel opening),
    /// so it follows the animation.
    final class AreaView: NSView {
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); NotificationCenter.default.post(name: CentreArea.moved, object: nil) }
        override func setFrameOrigin(_ p: NSPoint) { super.setFrameOrigin(p); NotificationCenter.default.post(name: CentreArea.moved, object: nil) }
    }
}

private struct WindowCentered: ViewModifier {
    @State private var shift: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: shift)
            // Measured where macOS put the item, not where it is drawn.
            .background(SlotProbe { new, animated in
                if animated { withAnimation(.easeInOut(duration: 0.2)) { shift = new } } else { shift = new }
            })
    }
}

/// Where the toolbar slot sits in the window, and how far its centre is from the window's.
private struct SlotProbe: NSViewRepresentable {
    let onShift: (CGFloat, Bool) -> Void
    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ v: ProbeView, context: Context) { v.onShift = onShift }

    final class ProbeView: NSView {
        var onShift: ((CGFloat, Bool) -> Void)?
        private var last: CGFloat = .nan
        /// A new value waits until it holds: the list and the toolbar don't move at the same
        /// moment (folding the sidebar moves the list ~0.1 s before the toolbar), and the shift
        /// measured in between is wrong.
        private var pending: (shift: CGFloat, since: Date)?
        private var timer: Timer?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate(); timer = nil
            observers.forEach(NotificationCenter.default.removeObserver); observers = []
            guard let window else { return }
            // Right away on resize / full screen; the light timer catches the toolbar moving
            // items around on its own (e.g. the sync button's text getting longer).
            for name in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification,
                         NSWindow.didExitFullScreenNotification, CentreArea.moved] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.measure() }
                })
            }
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.measure() }
            }
            DispatchQueue.main.async { [weak self] in self?.measure() }
        }

        override func layout() {
            super.layout()
            measure()
        }

        private func measure() {
            guard let window, bounds.width > 0, !isHiddenOrHasHiddenAncestor else { return }
            let slot = convert(bounds, to: nil)
            // The marked area, or the app's window (in full screen the toolbar lives in a window of its own).
            let target: CGFloat
            if let area = CentreArea.current, let w = area.window, !area.isHiddenOrHasHiddenAncestor, area.bounds.width > 0 {
                target = w.convertToScreen(area.convert(area.bounds, to: nil)).midX
            } else {
                let app = NSApp.windows.first { $0.styleMask.contains(.fullScreen) && $0.isVisible && $0 !== window } ?? window
                target = app.frame.midX
            }
            let slotOnScreen = window.convertToScreen(slot)
            var shift = target - slotOnScreen.midX
            // Never over the title (or its subtitle) on the left.
            if shift < 0, let titleEnd = titleEnd(in: window) {
                shift = max(shift, min(0, titleEnd + 12 - slot.minX))
            }
            shift = shift.rounded()
            guard shift != last else { pending = nil; return }
            if last.isNaN { last = shift; onShift?(shift, false); return }   // first placement
            if let p = pending, p.shift == shift {
                guard Date.now.timeIntervalSince(p.since) >= 0.12 else { return }
                pending = nil
                last = shift
                onShift?(shift, true)
            } else {
                pending = (shift, .now)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.measure() }
            }
        }

        /// Right edge of the window title shown in the toolbar, in window coordinates.
        private func titleEnd(in window: NSWindow) -> CGFloat? {
            let texts = Set([window.title, window.subtitle].filter { !$0.isEmpty })
            guard !texts.isEmpty, let root = window.contentView?.superview else { return nil }
            var end: CGFloat?
            func walk(_ v: NSView) {
                if let f = v as? NSTextField, !f.isHiddenOrHasHiddenAncestor, texts.contains(f.stringValue) {
                    let r = f.convert(f.bounds, to: nil)
                    // Only what's on the toolbar's row, left of us.
                    if r.maxX <= convert(bounds, to: nil).midX { end = max(end ?? r.maxX, r.maxX) }
                }
                v.subviews.forEach(walk)
            }
            walk(root)
            return end
        }

        deinit {
            timer?.invalidate()
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

