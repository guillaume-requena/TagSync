import SwiftUI

struct ContentView: View {
    @Bindable var library = Library.shared
    @State private var selection: Set<Track.ID> = []
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("displayMode") private var mode: DisplayMode = .list

    var body: some View {
        // The player sits under the split view, not over it, so nothing (graph dots) hides behind it.
        VStack(spacing: 0) {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 230)
        } detail: {
            HStack(spacing: 0) {
            VStack(spacing: 0) {
                FilterBar()
                Divider()
                if let error = library.errorMessage, !library.loadedOnce {
                    ContentUnavailableView {
                        Label("Pont TagSync injoignable", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Réessayer") { Task { await library.refresh() } }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !library.loadedOnce {
                    ProgressView("Lecture de la bibliothèque Rekordbox…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if mode == .list {
                    TrackTableView(selection: $selection)
                } else {
                    GraphView(mode: mode, selection: $selection)
                }
            }
            // Own panel rather than .inspector: the toolbar keeps its layout when it opens/closes.
            if showInspector {
                Divider()
                RightPanel(selection: $selection)
                    .frame(width: 320)
                    .transition(.move(edge: .trailing))
            }
            }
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
                    Button { withAnimation(.easeInOut(duration: 0.2)) { showInspector.toggle() } } label: {
                        Label("Infos", systemImage: "sidebar.trailing")
                    }
                }
            }
        }
        PlayerBar()
        }
        .task {
            // Don't start with the cursor blinking in the BPM "min" field (first text field of the window).
            try? await Task.sleep(for: .milliseconds(200))
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .onChange(of: library.source) { _, _ in selection = [] }
        .frame(minWidth: 900, minHeight: 500)
    }

    private var subtitle: String {
        guard let p = library.currentPlaylist else { return "" }
        if library.isEditable(p) { return p.pending ? "Set · en attente d'écriture dans Rekordbox" : "Set" }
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
    func body(content: Content) -> some View {
        content
            .background(CentreProbe { error in
                // The item stays centred in its slot, so growing it by 2·e on one side moves us by e.
                let next = min(max(pad - 2 * error, -800), 800)
                if abs(next - pad) >= 1 { pad = next }
            })
            .padding(.trailing, max(pad, 0))
            .padding(.leading, max(-pad, 0))
    }
}

private struct CentreProbe: NSViewRepresentable {
    let onError: (CGFloat) -> Void
    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ v: ProbeView, context: Context) { v.onError = onError }

    final class ProbeView: NSView {
        var onError: ((CGFloat) -> Void)?
        private var timer: Timer?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate()
            timer = nil
            guard window != nil else { return }
            // Toolbar items are moved around without telling their content: check a few times a second.
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.measure() }
            }
        }

        private func measure() {
            guard let window, !isHiddenOrHasHiddenAncestor, bounds.width > 0 else { return }
            // In full screen the toolbar has its own window, as wide as the screen.
            let error = window.frame.width / 2 - convert(bounds, to: nil).midX
            if abs(error) >= 1 { onError?(error.rounded()) }
        }

        deinit { timer?.invalidate() }
    }
}
