import SwiftUI

/// Sync with Rekordbox over Wi-Fi through tagsync_bridge.py running on the Mac.
struct SyncView: View {
    @ObservedObject private var bridge  = BridgeClient.shared
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var trash   = PhoneTrash.shared
    @Environment(\.dismiss) private var dismiss

    @State private var preview: [BridgeChange] = []
    @State private var showPreview = false

    var body: some View {
        NavigationView {
            Form {
                connectionSection
                syncSection
                Section {
                    NavigationLink { ChangesView() } label: {
                        Label("iPhone Changes", systemImage: "list.bullet.clipboard")
                    }
                    NavigationLink { PhoneTrashView() } label: {
                        Label("Corbeille", systemImage: trash.pending.isEmpty ? "trash" : "trash.fill")
                            .badge(trash.pending.count)
                    }
                }
                if bridge.isFirstSync { firstSyncSection }
                settingsSection
            }
            .navigationTitle("Rekordbox Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } }
            }
            .onAppear {
                bridge.startDiscovery()
                preview = bridge.pendingChanges()
                Task { await bridge.refreshStatus() }
            }
            .onDisappear { bridge.stopDiscovery() }
            .sheet(isPresented: $showPreview) { ChangesPreview(changes: preview) }
        }
    }

    // MARK: Sections

    private var connectionSection: some View {
        Section("Mac") {
            if let status = bridge.status {
                Label(status.host, systemImage: "desktopcomputer")
                if status.isCopy == true {
                    Label("Test copy of the Rekordbox library — your real library isn't changed",
                          systemImage: "doc.on.doc")
                        .foregroundColor(.blue)
                }
                if status.rekordboxRunning {
                    Label("Rekordbox is open — edits will be written when you close it",
                          systemImage: "clock")
                        .foregroundColor(.orange)
                } else {
                    Label("Rekordbox is closed — edits are written right away",
                          systemImage: "checkmark.circle")
                        .foregroundColor(.green)
                }
                if status.pendingChanges > 0 {
                    Label("\(status.pendingChanges) edit(s) waiting on the Mac", systemImage: "tray.full")
                }
                if let last = status.lastApply {
                    Text("Last write: \(last.summary)")
                        .font(.caption).foregroundColor(.secondary)
                }
            } else {
                HStack {
                    ProgressView()
                    Text(bridge.address == nil ? "Looking for your Mac…" : "Connecting to \(bridge.address!)…")
                        .foregroundColor(.secondary)
                }
                Text("Open TagSync on your Mac, on the same Wi-Fi.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private var syncSection: some View {
        Section {
            Button {
                preview = bridge.pendingChanges()
                showPreview = true
            } label: {
                HStack {
                    Label("Edits to send", systemImage: "arrow.up.circle")
                    Spacer()
                    Text("\(preview.count) track(s)").foregroundColor(.secondary)
                }
            }
            .disabled(preview.isEmpty)

            Button {
                Task {
                    await bridge.sync()
                    preview = bridge.pendingChanges()
                    // The outcome, felt: done or failed.
                    if bridge.errorMessage != nil { Haptics.error() } else { Haptics.success() }
                }
            } label: {
                HStack {
                    Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if bridge.isBusy { ProgressView() }
                }
            }
            .disabled(bridge.isBusy || bridge.status == nil || bridge.token.isEmpty || library.tracks.isEmpty)

            if let msg = bridge.message {
                Label(msg, systemImage: "checkmark.circle.fill").foregroundColor(.green)
            }
            if let err = bridge.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
            }
            if let last = bridge.lastSync {
                Text("Last sync \(last.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundColor(.secondary)
            }
        } footer: {
            Text("Sends your phone edits (tags, removed tags, rating, genre, label), then pulls the latest tags, BPM, key and playlists from Rekordbox. Your phone tags are backed up first in Files › TagSync › Backups.")
        }
    }

    private var firstSyncSection: some View {
        Section("First sync") {
            Text("The first sync never deletes anything from your phone: tags that Rekordbox doesn't have are kept and sent to Rekordbox.")
                .font(.callout)
        }
    }

    private var settingsSection: some View {
        Section {
            SecureField("Token", text: $bridge.token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Connection")
        } footer: {
            Text("The code is shown on the Mac in TagSync › Settings › iPhone. The Mac is found automatically when both are on the same Wi-Fi.")
        }
    }
}

/// Read-only list of what the next sync will send.
private struct ChangesPreview: View {
    let changes: [BridgeChange]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List(changes) { c in
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.title).font(.headline)
                    Text(c.artist).font(.subheadline).foregroundColor(.secondary)
                    if !c.addTags.isEmpty {
                        Text("+ " + c.addTags.map(\.name).joined(separator: ", ")).foregroundColor(.green)
                    }
                    if !c.removeTags.isEmpty {
                        Text("− " + c.removeTags.map(\.name).joined(separator: ", ")).foregroundColor(.red)
                    }
                    if let r = c.rating { Text("Rating → \(String(repeating: "★", count: r))") }
                    if let g = c.genre  { Text("Genre → \(g)") }
                    if let l = c.label  { Text("Label → \(l)") }
                }
                .font(.caption)
            }
            .navigationTitle("\(changes.count) track(s) to send")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Tracks deleted on the phone, waiting for the next sync. Swipe to put one back.
private struct PhoneTrashView: View {
    @ObservedObject private var trash = PhoneTrash.shared

    var body: some View {
        List {
            Section {
                ForEach(trash.pending.reversed()) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.title).lineLimit(1)
                        Text(e.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button { withAnimation(Motion.standard) { trash.putBack([e.id]) } } label: {
                            Label("Remettre", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                        }
                        .tint(.blue)
                    }
                }
            } footer: {
                Text("À la prochaine synchro, ces morceaux vont dans la corbeille de TagSync sur le Mac. Rien n'est effacé tant que tu ne la vides pas sur le Mac. Ils restent dans l'app Musique de l'iPhone jusqu'à sa prochaine synchro avec le Mac.")
            }
        }
        .overlay {
            if trash.pending.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "trash").font(.largeTitle).foregroundColor(.secondary)
                    Text("Rien à envoyer").font(.headline)
                    Text("Glisse un morceau vers la gauche › Supprimer.")
                        .font(.subheadline).foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Corbeille")
        .navigationBarTitleDisplayMode(.inline)
    }
}
