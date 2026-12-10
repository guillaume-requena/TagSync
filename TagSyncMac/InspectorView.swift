import AudioToolbox
import SwiftUI

struct InspectorView: View {
    let selection: Set<Track.ID>
    var library = Library.shared
    @State private var newTag: [TagCategory: String] = [:]
    @State private var audio: AudioFileInfo?
    @State private var toDelete: [String]?

    var player = Player.shared

    /// The selected track; with nothing selected (e.g. after switching playlist), the one playing.
    private var track: Track? {
        if selection.count == 1 { return selection.first.flatMap { library.byId[$0] } }
        if selection.isEmpty, let id = player.current?.id { return library.byId[id] }
        return nil
    }

    var body: some View {
        if let t = track {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ArtworkView(track: t)
                    CoverOffer(track: t)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.headline).textSelection(.enabled)
                            Text(t.artist).foregroundStyle(.secondary).textSelection(.enabled)
                            OnKeyBadge(trackId: t.id)
                        }
                        Spacer(minLength: 4)
                        AddToSetButton(trackId: t.id)
                    }

                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                        info("BPM", t.bpmText)
                        info("Clé", t.key)
                        info("Durée", t.durationText)
                        GridRow {
                            Text("Genre").foregroundStyle(.secondary)
                            ValuePicker(value: t.genre, options: library.genres) { library.set(.genre, $0, for: t.id) }
                        }
                        GridRow {
                            Text("Label").foregroundStyle(.secondary)
                            // Your labels (Settings › Labels, same list as the iPhone), plus the track's own.
                            ValuePicker(value: t.label,
                                        options: (library.myLabels.contains(t.label) || t.label.isEmpty ? [] : [t.label])
                                                 + library.myLabels) { library.set(.label, $0, for: t.id) }
                        }
                        editable("Album", t.album, .album, t)
                        info("Ajouté", t.addedDate)
                        info("Bitrate", audio?.bitrateText ?? "")
                        info("Sample rate", audio?.sampleRateText ?? "")
                    }
                    .font(.callout)
                    .task(id: t.path) {
                        audio = nil
                        let read = await AudioFileInfo.read(t.path)
                        if !Task.isCancelled { audio = read }
                    }

                    HStack {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: t.path)])
                        } label: {
                            Label("Afficher dans le Finder", systemImage: "folder")
                        }
                        .disabled(!t.playable)
                        .help(t.path)
                        Spacer()
                        Button(role: .destructive) { toDelete = [t.id] } label: {
                            Label("Supprimer", systemImage: "trash")
                        }
                        .help("Supprimer ce morceau de ta bibliothèque (Rekordbox, Musique, fichier à la corbeille)")
                    }
                    .controlSize(.small)

                    HStack {
                        Text("Note").foregroundStyle(.secondary)
                        RatingView(rating: t.rating) { library.setRating($0, for: t.id) }
                            .scaleEffect(1.4, anchor: .leading)
                    }

                    ForEach(TagCategory.allCases) { cat in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(cat.title).font(.subheadline.weight(.semibold))
                            FlowLayout {
                                ForEach(library.myTags[cat] ?? [], id: \.self) { name in
                                    let on = t.tags(cat).contains(name)
                                    Chip(text: name, selected: on) { library.toggleTag(name, cat, for: t.id) }
                                }
                            }
                            TextField("Nouveau tag…", text: Binding(get: { newTag[cat] ?? "" },
                                                                    set: { newTag[cat] = $0 }))
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .onSubmit {
                                    let name = (newTag[cat] ?? "").trimmingCharacters(in: .whitespaces)
                                    guard !name.isEmpty else { return }
                                    library.addTagValue(name, to: cat)
                                    if !t.tags(cat).contains(name) { library.toggleTag(name, cat, for: t.id) }
                                    newTag[cat] = ""
                                }
                        }
                    }

                    Text("Les modifs sont écrites dans Rekordbox dès qu'il est fermé.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .confirmDelete($toDelete)
        } else {
            PanelPlaceholder(icon: "music.note",
                             title: selection.isEmpty ? "Aucun morceau sélectionné" : "\(selection.count) morceaux sélectionnés",
                             text: selection.isEmpty ? "Lance ou sélectionne un morceau pour voir ses infos."
                                                     : "Sélectionne un seul morceau pour voir ses infos.")
        }
    }

    private func editable(_ label: String, _ value: String, _ field: Library.EditableField, _ t: Track) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            EditableValue(value: value) { library.set(field, $0, for: t.id) }
                .id(t.id + label)      // reset the text when another track is shown
        }
    }

    @ViewBuilder
    private func info(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }
}

/// Bitrate and sample rate, read from the audio file itself.
struct AudioFileInfo: Sendable {
    let bitrate: Int        // bit/s, 0 if unknown
    let sampleRate: Double  // Hz, 0 if unknown

    var bitrateText: String { bitrate > 0 ? "\(Int((Double(bitrate) / 1000).rounded())) kbps" : "" }
    var sampleRateText: String { sampleRate > 0 ? "\(Int(sampleRate)) Hz" : "" }

    /// nil when there is no local file (streaming track, file moved).
    @concurrent nonisolated static func read(_ path: String) async -> AudioFileInfo? {
        guard path.hasPrefix("/") else { return nil }
        var opened: AudioFileID?
        guard AudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, .readPermission, 0, &opened) == noErr,
              let file = opened else { return nil }
        defer { AudioFileClose(file) }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        let okFormat = AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format) == noErr
        var rate: UInt32 = 0
        size = UInt32(MemoryLayout.size(ofValue: rate))
        let okRate = AudioFileGetProperty(file, kAudioFilePropertyBitRate, &size, &rate) == noErr
        return AudioFileInfo(bitrate: okRate ? Int(rate) : 0, sampleRate: okFormat ? format.mSampleRate : 0)
    }
}

/// Under the artwork: a cover found online, with buttons to write it into the MP3 or reject it.
struct CoverOffer: View {
    let track: Track
    var covers = Covers.shared
    @State private var busy = false
    @State private var withAlbum = true

    var body: some View {
        let id = track.id
        Group {
        if covers.searching.contains(id) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Recherche de la pochette (Deezer, iTunes, Bandcamp)…")
            }
            .font(.caption).foregroundStyle(.secondary)
        } else if covers.notFound.contains(id) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text("Pas de pochette trouvée (ni Deezer, ni iTunes, ni Bandcamp).")
                Spacer(minLength: 0)
                Button("Réessayer") { Task { await covers.retry(track) } }
                    .controlSize(.small)
            }
            .font(.caption).foregroundStyle(.secondary)
        } else if covers.written.contains(id) {
            Label("Pochette écrite dans le MP3. Dans Rekordbox : clic droit › Recharger le tag.",
                  systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        } else if covers.images[id] != nil {
            let f = covers.info[id]
            let album = f?.album.flatMap { $0.isEmpty || !track.album.isEmpty ? nil : $0 }
            VStack(alignment: .leading, spacing: 6) {
                if let f {
                    Text(f.source == "ta bibliothèque"
                         ? "Même sortie que « \(f.artist) – \(f.title) » dans ta bibliothèque"
                         : "Pochette trouvée sur \(f.source) · « \(f.artist) – \(f.title) »")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let album {
                    Toggle("Mettre aussi l'album « \(album) »", isOn: $withAlbum)
                        .toggleStyle(.checkbox).font(.caption)
                }
                HStack {
                    Button {
                        busy = true
                        Task { await covers.commit(track, album: withAlbum ? album : nil); busy = false }
                    } label: {
                        Label("Écrire dans le MP3", systemImage: "square.and.arrow.down")
                    }
                    .disabled(busy || !track.path.lowercased().hasSuffix(".mp3"))
                    .help("Ajoute cette pochette au fichier. Rien d'autre n'est modifié.")
                    Button(role: .destructive) { covers.reject(track) } label: {
                        Label("Pas la bonne", systemImage: "xmark")
                    }
                    .disabled(busy)
                }
                .controlSize(.small)
                if let e = covers.error[id] {
                    Text(e).font(.caption).foregroundStyle(.red)
                }
            }
        }
        }
        // Selecting a track is enough: no need to play it for the search to start.
        .task(id: id) { await covers.lookup(track) }
        // No cover in the file: paste the track's SoundCloud page (or an image address) to get one.
        if !covers.hasOwn.contains(id), !covers.written.contains(id), !covers.searching.contains(id) {
            LinkCover(track: track)
        }
    }
}

/// Click to edit; Enter or leaving the field saves (empty = unchanged).
/// Genre and label are picked from a list, so no near-duplicate spellings appear.
struct ValuePicker: View {
    let value: String
    let options: [String]
    var onPick: (String) -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { g in
                Button { if g != value { onPick(g) } } label: {
                    if g == value { Label(g, systemImage: "checkmark") } else { Text(g) }
                }
            }
        } label: {
            Text(value.isEmpty ? "—" : value)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.visible)
        .fixedSize()
        .help("Choisis dans la liste · écrit dans Rekordbox à sa fermeture")
    }
}

struct EditableValue: View {
    let value: String
    var onCommit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("—", text: $text)
            .textFieldStyle(.plain)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, v in if !focused { text = v } }
            .onSubmit(commit)
            .onChange(of: focused) { _, f in if !f { commit() } }
            .help("Clique pour modifier · écrit dans Rekordbox à sa fermeture")
    }

    private func commit() {
        let v = text.trimmingCharacters(in: .whitespaces)
        if v.isEmpty { text = value } else if v != value { onCommit(v) }
    }
}

/// Under the artist: the USB keys this track is on (as exported, plugged in or not).
struct OnKeyBadge: View {
    let trackId: String
    var usb = USBKeys.shared

    var body: some View {
        let keys = usb.keys.filter { $0.keyTracks[trackId] != nil }
        if !keys.isEmpty {
            Label("Sur la clé \(keys.map(\.name).joined(separator: ", "))", systemImage: "externaldrive.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .help("Ce morceau est dans une playlist exportée sur la clé.")
        }
    }
}

/// « Coller un lien » under the artwork: a SoundCloud page or an image address → a cover to write.
struct LinkCover: View {
    let track: Track
    var covers = Covers.shared
    @State private var open = false
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if open {
                HStack(spacing: 6) {
                    TextField("Lien SoundCloud, Spotify ou YouTube", text: $link)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(fetch)
                    Button("OK", action: fetch).disabled(link.isEmpty)
                }
                .controlSize(.small)
                Text("Le lien du morceau sur SoundCloud, Spotify (album ou titre) ou YouTube, ou l'adresse d'une image.")
                    .font(.caption).foregroundStyle(.tertiary)
            } else {
                Button {
                    open = true
                    if let s = NSPasteboard.general.string(forType: .string), s.contains("soundcloud.com") || s.contains("spotify.com") || s.contains("spotify.link")
                        || s.contains("youtube.com") || s.contains("youtu.be") { link = s }
                } label: {
                    Label("Pochette depuis un lien (SoundCloud, Spotify, YouTube)…", systemImage: "link")
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            if let e = covers.error[track.id], covers.images[track.id] == nil {
                Text(e).font(.caption).foregroundStyle(.red)
            }
        }
        .onChange(of: track.id) { _, _ in open = false; link = "" }
    }

    private func fetch() {
        let l = link
        Task { await covers.fromLink(track, link: l); if covers.images[track.id] != nil { open = false; link = "" } }
    }
}
