import Photos
import SwiftUI

/// Tracks toolbar: opens « À télécharger », with a dot when screenshots brought new ones.
struct WishlistToolbarButton: View {
    let slot: CGFloat
    @ObservedObject private var store = WishlistStore.shared
    @State private var showList = false

    var body: some View {
        let new = store.newCount
        Button { showList = true } label: {
            icon
                .frame(width: slot, height: slot)
                .overlay(alignment: .topTrailing) {
                    if new > 0 {
                        Circle().fill(.red).frame(width: 8, height: 8)
                    }
                }
        }
        .accessibilityLabel("À télécharger")
        .accessibilityValue(store.isScanning ? "Lecture des captures d'écran en cours"
                            : new > 0 ? "\(new) nouveau\(new > 1 ? "x" : "")" : "")
        .sheet(isPresented: $showList) { WishlistView() }
    }

    /// While screenshots are being read, the symbol's circle becomes a blue ring that fills
    /// as the scan goes, so the bar shows something is happening.
    @ViewBuilder private var icon: some View {
        if store.isScanning {
            let progress = store.toScan > 0 ? Double(store.scanned) / Double(store.toScan) : 0
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.35), lineWidth: 1.8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.standard, value: progress)
                Image(systemName: "arrow.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .frame(width: 21, height: 21)
        } else {
            Image(systemName: "arrow.down.circle")
        }
    }
}

struct WishlistView: View {
    @ObservedObject private var store = WishlistStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var editing: WishlistEntry?
    @State private var previewing: WishlistEntry?
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<UUID>()
    @State private var confirmRemoval = false

    private var isSelecting: Bool { editMode == .active }

    var body: some View {
        NavigationView {
            content
                .navigationTitle("À télécharger")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if store.canRead && !store.entries.isEmpty {
                            // An icon in a fixed frame: a text label changing width made the
                            // glass button jump.
                            Button { setSelecting(!isSelecting) } label: {
                                Image(systemName: isSelecting ? "xmark" : "checkmark.circle")
                                    .frame(width: 30, height: 30)
                                    // Swap at once: the edit-mode animation cross-faded the
                                    // tick and the cross over each other.
                                    .id(isSelecting)
                                    .transition(.identity)
                                    .transaction { $0.animation = nil }
                            }
                            .accessibilityLabel(isSelecting ? "Annuler la sélection" : "Sélectionner")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("OK") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        if isSelecting {
                            let all = Set(store.entries.map(\.id))
                            Button(selection == all ? "Tout désélectionner" : "Tout sélectionner") {
                                selection = selection == all ? [] : all
                            }
                            Spacer()
                            Button(role: .destructive) { confirmRemoval = true } label: {
                                Text(selection.isEmpty ? "Retirer" : "Retirer (\(selection.count))")
                            }
                            .disabled(selection.isEmpty)
                        }
                    }
                }
                .confirmationDialog(removalTitle, isPresented: $confirmRemoval, titleVisibility: .visible) {
                    Button("Retirer", role: .destructive) {
                        store.remove(selection)
                        setSelecting(false)
                    }
                } message: {
                    Text("Ils ne reviendront pas au prochain scan.")
                }
        }
        .onAppear { store.scanIfAllowed() }
        // On leaving, not opening: what the visit found doesn't light the button again.
        .onDisappear { store.markOpened() }
        .sheet(item: $editing) { WishlistEditSheet(entry: $0) }
        .sheet(item: $previewing) { ScreenshotPreview(entry: $0) }
    }

    private var removalTitle: String {
        selection.count == 1 ? "Retirer ce son ?" : "Retirer ces \(selection.count) sons ?"
    }

    private func setSelecting(_ on: Bool) {
        selection = []
        withAnimation(Motion.standard) { editMode = on ? .active : .inactive }
    }

    @ViewBuilder private var content: some View {
        switch store.authorization {
        case .notDetermined:
            message(icon: "photo.on.rectangle.angled",
                    text: "TagSync lit tes captures d'écran de lecteurs de musique (SoundCloud, Spotify, Shazam…) pour noter les sons que tu veux. Tout reste sur ton iPhone.",
                    button: "Autoriser l'accès aux photos") {
                Task { await store.requestAccess() }
            }
        case .denied, .restricted:
            message(icon: "lock",
                    text: "TagSync n'a pas accès à tes photos. Autorise-le dans Réglages pour lire tes captures d'écran.",
                    button: "Ouvrir Réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        default:
            list
        }
    }

    private var list: some View {
        List(selection: $selection) {
            if store.authorization == .limited {
                Text("Accès limité : TagSync ne voit que les photos que tu lui as choisies.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            // Progress in the list, not the bar: a spinner and a count crammed into a glass
            // button looked broken.
            if store.isScanning {
                VStack(alignment: .leading, spacing: 8) {
                    Text(store.toScan > 0
                         ? "Lecture des captures d'écran… \(store.scanned) sur \(store.toScan)"
                         : "Recherche de nouvelles captures d'écran…")
                        .font(.footnote).monospacedDigit().foregroundColor(.secondary)
                    ProgressView(value: Double(store.scanned), total: Double(max(store.toScan, 1)))
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            Section {
                if store.entries.isEmpty && !store.isScanning {
                    Text("Aucun son trouvé pour l'instant. Fais une capture d'écran d'un lecteur, puis reviens ici.")
                        .font(.subheadline).foregroundColor(.secondary)
                        .padding(.vertical, 8)
                }
                ForEach(store.entries) { entry in
                    row(entry)
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        // Starts the scan and lets go: a long scan shows in the progress row, not a spinner
        // stuck at the top.
        .refreshable { store.scanIfAllowed() }
        .animation(Motion.standard, value: store.entries)
    }

    private func row(_ entry: WishlistEntry) -> some View {
        HStack(spacing: 12) {
            if isSelecting {
                // Plain content while selecting, so a tap anywhere picks the row.
                thumbnail(entry)
                rowText(entry)
            } else {
                Button { previewing = entry } label: { thumbnail(entry) }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Voir la capture d'écran")
                Button { editing = entry } label: { rowText(entry) }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Modifier le titre et l'artiste")
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { store.remove([entry.id]) } label: {
                Label("Retirer", systemImage: "trash").labelStyle(.iconOnly)
            }
        }
    }

    private func thumbnail(_ entry: WishlistEntry) -> some View {
        WishlistThumbnail(url: store.thumbnailURL(for: entry))
            .frame(width: 44, height: 88)
    }

    private func rowText(_ entry: WishlistEntry) -> some View {
        let owned = store.inLibrary.contains(entry.id)
        return VStack(alignment: .leading, spacing: 3) {
            Text(entry.title.isEmpty ? "Titre inconnu" : entry.title)
                .font(.headline).foregroundColor(.primary).lineLimit(2)
            Text(entry.artist.isEmpty ? "Artiste inconnu" : entry.artist)
                .font(.subheadline).foregroundColor(.secondary).lineLimit(1)
            Text("\(entry.app.rawValue) · \(entry.shotDate.formatted(.dateTime.day().month(.abbreviated)))")
                .font(.caption).foregroundColor(.secondary)
            if owned {
                Label("Déjà dans ta bibliothèque", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundColor(.green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func message(icon: String, text: String, button: String,
                         action: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 44)).foregroundColor(.secondary)
            Text(text).multilineTextAlignment(.center).foregroundColor(.secondary)
            Button(button, action: action).buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The saved thumbnail, read from disk once the row shows.
private struct WishlistThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color(.tertiarySystemFill))
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .task(id: url) {
                let url = url
                image = await Task.detached(priority: .utility) {
                    UIImage(contentsOfFile: url.path)
                }.value
            }
    }
}

/// Title and artist by hand, for when the OCR got them wrong.
private struct WishlistEditSheet: View {
    let entry: WishlistEntry
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var artist: String

    init(entry: WishlistEntry) {
        self.entry = entry
        _title = State(initialValue: entry.title)
        _artist = State(initialValue: entry.artist)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("Titre", text: $title)
                    TextField("Artiste", text: $artist)
                }
                Section {
                    // The two lines often come out the wrong way round.
                    Button {
                        (title, artist) = (artist, title)
                    } label: {
                        Label("Inverser titre et artiste", systemImage: "arrow.up.arrow.down")
                    }
                }
                Section {
                    WishlistThumbnail(url: WishlistStore.shared.thumbnailURL(for: entry))
                        .frame(height: 320)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Capture d'écran")
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle("Modifier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        WishlistStore.shared.update(entry.id, title: title, artist: artist)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// The screenshot full size, from Photos; the thumbnail if it's gone from there.
private struct ScreenshotPreview: View {
    let entry: WishlistEntry
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationView {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        .task {
            let asset = PHAsset.fetchAssets(withLocalIdentifiers: [entry.assetID], options: nil).firstObject
            if let asset, let full = await ScreenshotReader.image(for: asset, side: 2600) {
                image = full
            } else {
                image = UIImage(contentsOfFile: WishlistStore.shared.thumbnailURL(for: entry).path)
            }
        }
    }
}
