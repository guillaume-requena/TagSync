import SwiftUI

@main
struct TagSyncMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var library = Library.shared

    var body: some Scene {
        Window("TagSync", id: "main") {
            ContentView()
                .task { await library.refresh() }
                .task { await Updates.shared.checkIfDue() }
        }
        // The window can't be (or reopen) narrower than the content: otherwise the sidebar
        // comes up shifted and cut off at launch.
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) { SettingsCommand() }
            CommandMenu("Lecture") {
                Button("Lecture / Pause") { Player.shared.togglePlay() }
                    .keyboardShortcut("p", modifiers: .command)
                Button("Morceau suivant") { Player.shared.next() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Morceau précédent") { Player.shared.previous() }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                Divider()
                Button("Avancer de 30 s") { Player.shared.skip(30) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Reculer de 30 s") { Player.shared.skip(-30) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            }
            CommandGroup(after: .sidebar) {
                PanelCommands()
                ThemeMenu()
            }
            CommandGroup(after: .newItem) {
                Button("Recharger la bibliothèque") { Task { await library.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarPanel()
        } label: {
            Image(systemName: menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIcon: String {
        guard let s = library.status else { return "arrow.triangle.2.circlepath" }
        return s.pendingChanges > 0 ? "clock.arrow.circlepath" : "arrow.triangle.2.circlepath"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep an eye on the bridge while the app runs (menu bar icon + toolbar).
        Task { @MainActor in
            while true {
                await Library.shared.refreshStatus()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    /// Closing the window keeps TagSync in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuBarPanel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SyncStatusPanel()
            Divider()
            HStack {
                Button("Ouvrir TagSync") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quitter") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// Bridge / Rekordbox state, shared by the menu bar panel and the toolbar popover.
struct SyncStatusPanel: View {
    var library = Library.shared
    @State private var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TagSync").font(.headline)
            if let s = library.status {
                row(s.rekordboxRunning ? "Rekordbox ouvert" : "Rekordbox fermé",
                    s.rekordboxRunning ? "lock.fill" : "lock.open.fill",
                    s.rekordboxRunning ? .orange : .green)
                if !library.conflicts.isEmpty {
                    ConflictsView()
                } else if s.pendingChanges == 0 {
                    row("Tout est écrit dans Rekordbox", "checkmark.circle.fill", .green)
                } else {
                    row("\(s.pendingChanges) modif\(s.pendingChanges > 1 ? "s" : "") en attente",
                        "clock.arrow.circlepath", .orange)
                    Text(s.rekordboxRunning
                         ? "Elles seront écrites dès que tu quitteras Rekordbox (sauvegarde faite avant)."
                         : "Écriture automatique dans quelques secondes.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !s.rekordboxRunning {
                        Button(writing ? "Écriture…" : "Écrire maintenant") {
                            writing = true
                            Task { await library.writeNow(); writing = false }
                        }
                        .disabled(writing)
                    }
                }
                if let last = s.lastApply {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dernière écriture : \(last.appliedAt.replacingOccurrences(of: "T", with: " "))")
                        Text(last.summary).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
                row("iPhone : synchro possible sur le Wi-Fi", "iphone", .secondary)
            } else {
                row("Pont injoignable", "exclamationmark.triangle.fill", .red)
                Text("Il démarre tout seul avec TagSync. Si ça dure, regarde ~/Library/Logs/TagSync/bridge.log.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let err = library.errorMessage, library.loadedOnce {
                Text(err).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await library.loadConflicts() }
    }

    private func row(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
    }
}

/// The phone and the Mac changed the same thing: pick which one goes to Rekordbox.
struct ConflictsView: View {
    var library = Library.shared
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("\(library.conflicts.count) conflit\(library.conflicts.count > 1 ? "s" : "") avec le téléphone",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text("Rien n'est écrit dans Rekordbox tant qu'ils ne sont pas réglés.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(library.conflicts) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Text("\(c.artist) · \(c.fieldTitle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            HStack {
                                Button { pick(c, "mac") } label: {
                                    Label(c.mac.description, systemImage: "laptopcomputer")
                                }
                                Button { pick(c, "phone") } label: {
                                    Label(c.phone.description, systemImage: "iphone")
                                }
                            }
                            .controlSize(.small)
                            .disabled(busy)
                        }
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 260)
        }
    }

    private func pick(_ c: Conflict, _ keep: String) {
        busy = true
        Task { await library.resolve(c, keep: keep); busy = false }
    }
}
