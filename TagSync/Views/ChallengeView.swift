import SwiftUI

private let fr = Locale(identifier: "fr_FR")

/// « Défi », full screen from the flame in Tracks: today's goal and the last days, then a
/// session one track at a time, then what it gave. No mini player: Now Playing is a cover too,
/// and the session has its own play button.
struct ChallengeView: View {
    @ObservedObject private var store = ChallengeStore.shared

    var body: some View {
        NavigationStack {
            Group {
                if store.session != nil {
                    ChallengeSessionView()
                } else if let summary = store.summary {
                    ChallengeSummaryView(session: summary)
                } else {
                    ChallengeHomeView()
                }
            }
        }
    }
}

/// Closes the Défi screen.
private struct CloseChallengeButton: View {
    var body: some View {
        Button { ChallengeStore.shared.isPresented = false } label: {
            Image(systemName: "xmark")
        }
        .accessibilityLabel("Fermer")
    }
}

// MARK: – Home

private struct ChallengeHomeView: View {
    @ObservedObject private var store = ChallengeStore.shared
    @ObservedObject private var library = MusicLibrary.shared
    @State private var showSettings = false

    var body: some View {
        let done = store.doneToday
        let quota = store.quotaToday
        let left = max(quota - done, 0)
        let available = store.candidateIDs.count
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(done: done, quota: quota)

                ChallengeCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Aujourd'hui je tague").font(.headline)
                        HStack {
                            Text("Genre").foregroundStyle(.secondary)
                            Spacer()
                            genreMenu
                        }
                        Picker("Ordre", selection: Binding(get: { store.order }, set: { store.order = $0 })) {
                            ForEach(ChallengeData.Order.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(available == 0 ? "Aucun morceau à taguer avec ce choix."
                             : "\(available) morceau\(available > 1 ? "x" : "") à taguer")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button {
                            store.start(count: left > 0 ? left : 10)
                        } label: {
                            Label(left > 0 ? "Commencer · \(min(left, available))" : "Session bonus · 10",
                                  systemImage: "play.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(available == 0)
                    }
                }

                ChallengeProgressCard()
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Défi")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { CloseChallengeButton() }
            ToolbarItem(placement: .primaryAction) {
                Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Réglages du défi")
            }
        }
        .sheet(isPresented: $showSettings) { ChallengeSettingsView() }
        .onAppear { store.refresh() }
        // A sync or a tag edited elsewhere changes what's left; counted once things settle.
        .onReceive(TagStore.shared.$tagMap.debounce(for: .milliseconds(400), scheduler: RunLoop.main)) { _ in
            store.refresh()
        }
        .onReceive(library.$tracks.dropFirst()) { _ in store.refresh() }
    }

    private func header(done: Int, quota: Int) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(fr)).capitalized)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                StreakBadge(streak: store.streak)
                Text(quota == 0 ? "Jour de repos. Une session bonus reste possible."
                     : done >= quota ? "Objectif du jour atteint. Le reste, c'est du bonus."
                     : "Encore \(quota - done) morceau\(quota - done > 1 ? "x" : "") pour tenir ton objectif.")
                    .font(.callout)
                    .foregroundStyle(done >= quota && quota > 0 ? .green : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ZStack {
                ChallengeRing(done: done, quota: quota)
                VStack(spacing: 0) {
                    Text("\(done)").font(.title.weight(.bold)).monospacedDigit()
                    Text(quota > 0 ? "sur \(quota)" : "bonus").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityHidden(true)
            }
            .frame(width: 96, height: 96)
        }
    }

    private var genreMenu: some View {
        Menu {
            Button {
                store.genres = []
            } label: {
                if store.genres.isEmpty { Label("Tous", systemImage: "checkmark") } else { Text("Tous") }
            }
            ForEach(store.genresLeft.prefix(30), id: \.genre) { g in
                Button {
                    var set = store.genres
                    if set.contains(g.genre) { set.remove(g.genre) } else { set.insert(g.genre) }
                    store.genres = set
                } label: {
                    if store.genres.contains(g.genre) {
                        Label("\(g.genre) · \(g.count)", systemImage: "checkmark")
                    } else {
                        Text("\(g.genre) · \(g.count)")
                    }
                }
            }
        } label: {
            Text(store.genres.isEmpty ? "Tous" : store.genres.sorted().joined(separator: ", "))
                .lineLimit(1)
        }
    }
}

// MARK: – Session

private struct ChallengeSessionView: View {
    @ObservedObject private var store = ChallengeStore.shared
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var tagDefs = TagDefinitions.shared
    @ObservedObject private var player = ChallengePlayer.shared
    @State private var confirmStop = false

    private var session: ChallengeSession? { store.session }

    private var track: Track? {
        guard let s = session, s.ids.indices.contains(s.index) else { return nil }
        return library.tracksById[s.ids[s.index]]
    }

    private var isLast: Bool {
        guard let s = session else { return false }
        return s.index + 1 >= s.ids.count
    }

    var body: some View {
        Group {
            if let t = track {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header(t)
                        tagSections(t)
                    }
                    .padding()
                }
                .id(t.id)
                .background(Color(.systemGroupedBackground))
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .blur(radius: store.isPaused ? 8 : 0)
                .allowsHitTesting(!store.isPaused)
                .overlay { if store.isPaused { pausedCover } }
            } else {
                // Gone from the library meanwhile: on to the next one.
                Color(.systemGroupedBackground).onAppear { store.advance() }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                // Down: the screen goes, the Défi goes on (its music too) while you look around.
                Button { store.isPresented = false } label: { Image(systemName: "chevron.down") }
                    .accessibilityLabel("Réduire le défi")
            }
            ToolbarItem(placement: .principal) { progressTitle }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { confirmStop = true } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Arrêter le défi")
            }
        }
        .alert("Arrêter le défi ?", isPresented: $confirmStop) {
            Button("Arrêter", role: .destructive) { store.stopAndClose() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les morceaux déjà tagués restent comptés pour aujourd'hui.")
        }
        .onAppear { if let t = track, !store.isPaused { player.load(t, autoplay: false) } }
        .onChange(of: session?.index) { _ in
            if let t = track { player.load(t, autoplay: true) }
        }
    }

    private var progressTitle: some View {
        let s = session
        let count = s?.total ?? 0
        let index = s?.position ?? 0
        return VStack(spacing: 4) {
            Text("\(index) / \(count)").font(.headline.monospacedDigit())
            ProgressView(value: Double(max(index - 1, 0)), total: Double(max(count, 1)))
                .frame(width: 200)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Morceau \(index) sur \(count)")
    }

    // MARK: Header

    /// As on the Mac: the track on the left, its artwork on the right.
    private func header(_ t: Track) -> some View {
        let tags = tagStore.tags(for: t.id)
        let genre = tags.genreOverride.isEmpty ? t.genre : tags.genreOverride
        let bpm = t.shownBPM
        let meta = [genre, bpm > 0 ? "\(Int(bpm.rounded())) BPM" : "", tags.key].filter { !$0.isEmpty }
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(t.title)
                    .font(.title3.weight(.bold))
                    .lineLimit(3)
                Text(t.artist)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !meta.isEmpty {
                    Text(meta.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                StarRatingView(rating: Binding(get: { tagStore.tags(for: t.id).rating },
                                               set: { tagStore.setRating($0, forTrack: t.id) }))
                    .padding(.top, 4)
                if player.unavailable {
                    Label("Fichier absent de l'iPhone", systemImage: "icloud.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            TrackArtworkView(track: t, size: 110)
                .accessibilityHidden(true)
        }
    }

    // MARK: Tags

    /// The sections' French names, as on the Mac (Rekordbox names them in English).
    private func title(_ category: TagCategory) -> String {
        switch category.id {
        case "energy": return "Énergie"
        case "style": return "Style"
        case "components": return "Éléments"
        case "situation": return "Situation"
        default: return category.name
        }
    }

    private func tagSections(_ t: Track) -> some View {
        let tags = tagStore.tags(for: t.id)
        return VStack(alignment: .leading, spacing: 16) {
            if tagDefs.isEmpty {
                Text("Synchronise avec le Mac pour charger tes tags Rekordbox.")
                    .foregroundStyle(.secondary)
            }
            ForEach(tagDefs.categories) { category in
                VStack(alignment: .leading, spacing: 8) {
                    Text(title(category)).font(.headline)
                    ChipFlow(spacing: 6) {
                        ForEach(category.tags, id: \.self) { name in
                            TagChip(text: name, selected: tags[category.id].contains(name)) {
                                if category.single {
                                    tagStore.toggleExclusive(tag: name, inCategory: category.id, forTrack: t.id)
                                } else {
                                    tagStore.toggle(tag: name, inCategory: category.id, forTrack: t.id)
                                }
                                Haptics.selection()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            ChallengeScrubber(progress: player.progress)
                .disabled(player.unavailable)
            // All three labels share one height, so the buttons line up.
            HStack(spacing: 10) {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: Self.barLabelHeight)
                }
                .buttonStyle(.bordered)
                .disabled(player.unavailable)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")

                Button { store.goBack() } label: {
                    Image(systemName: "chevron.backward")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: Self.barLabelHeight)
                }
                .buttonStyle(.bordered)
                .disabled((session?.index ?? 0) == 0)
                .accessibilityLabel("Morceau précédent")

                Button { store.advance() } label: {
                    Group {
                        if isLast {
                            Text("Terminer").font(.headline)
                        } else {
                            Image(systemName: "chevron.forward").font(.title3.weight(.semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.barLabelHeight)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(isLast ? "Terminer le défi" : "Morceau suivant")
            }
            .controlSize(.large)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private static let barLabelHeight: CGFloat = 30

    /// Paused for other music: back to it, or a new Défi instead.
    private var pausedCover: some View {
        VStack(spacing: 12) {
            Text("Défi en pause").font(.headline)
            Button { store.resume() } label: {
                Label("Reprendre le défi", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button { store.startOver() } label: {
                Text("Lancer un nouveau défi").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .padding(20)
        .frame(maxWidth: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.15))
    }

}

/// A tag you can hit with a thumb, as on the Mac's Défi.
private struct TagChip: View {
    let text: String
    let selected: Bool
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(text)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? Color.accentColor : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .animation(.easeOut(duration: 0.12), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The playing position, as a waveform: touch or drag it to move in the track; the round
/// buttons jump 10 s back or ahead.
private struct ChallengeScrubber: View {
    @ObservedObject var progress: ChallengeProgress
    @State private var dragging: Double?

    var body: some View {
        let duration = max(progress.duration, 1)
        let shown = min(dragging ?? progress.time, duration)
        HStack(spacing: 12) {
            SkipButton(symbol: "gobackward.10", label: "Reculer de 10 secondes") {
                ChallengePlayer.shared.skip(by: -10)
            }
            VStack(spacing: 3) {
                GeometryReader { geo in
                    WaveformShape(levels: progress.waveform, fraction: shown / duration)
                        .contentShape(Rectangle())
                        // The cursor sits under the finger: no animation catching up behind it.
                        .transaction { $0.animation = nil }
                        // Follows the finger from the first touch; the track moves on release.
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                progress.isScrubbing = true
                                dragging = min(max(v.location.x / max(geo.size.width, 1), 0), 1) * duration
                            }
                            .onEnded { _ in
                                if let target = dragging { ChallengePlayer.shared.seek(to: target) }
                                dragging = nil
                                progress.isScrubbing = false
                            })
                }
                .frame(height: 36)
                HStack {
                    Text(Self.format(shown))
                    Spacer()
                    Text("-" + Self.format(max(duration - shown, 0)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position dans le morceau")
            .accessibilityValue(Self.format(shown))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: ChallengePlayer.shared.skip(by: 10)
                case .decrement: ChallengePlayer.shared.skip(by: -10)
                @unknown default: break
                }
            }
            SkipButton(symbol: "goforward.10", label: "Avancer de 10 secondes") {
                ChallengePlayer.shared.skip(by: 10)
            }
        }
    }

    private static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Bars like a SoundCloud waveform, coloured by section: blue where the bass carries the
/// track (drops, grooves), warm where it drops out (intros, breakdowns). Played bars are bright,
/// the rest dimmed, with a line at the playing position. Small flat bars until it's worked out.
private struct WaveformShape: View {
    let levels: [WaveBar]
    let fraction: Double

    var body: some View {
        Canvas { context, size in
            let count = levels.isEmpty ? ChallengePlayer.waveformBars : levels.count
            let step = size.width / CGFloat(count)
            let barWidth = max(step * 0.62, 1)
            let played = size.width * CGFloat(fraction)
            for i in 0..<count {
                let bar = levels.isEmpty ? nil : levels[i]
                let height = max(size.height * CGFloat(bar?.level ?? 0.08), 2)
                let x = CGFloat(i) * step + (step - barWidth) / 2
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                let isPlayed = x + barWidth / 2 <= played
                let color = bar.map { Self.color(bass: $0.bass) } ?? Color(.systemGray3)
                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                             with: .color(color.opacity(isPlayed ? 1 : 0.38)))
            }
            let line = CGRect(x: min(max(played - 1, 0), size.width - 2), y: 0, width: 2, height: size.height)
            context.fill(Path(roundedRect: line, cornerRadius: 1), with: .color(.primary))
        }
    }

    /// From warm orange (no bass) to deep blue (all bass).
    private static func color(bass: Float) -> Color {
        let t = Double(min(max(bass, 0), 1))
        return Color(hue: 0.08 + (0.62 - 0.08) * t, saturation: 0.75, brightness: 0.95 - 0.1 * t)
    }
}

/// A round grey button, as in Apple's players.
private struct SkipButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 42, height: 42)
                .background(Color(.tertiarySystemFill), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .accessibilityLabel(label)
    }
}

/// Chips in rows, wrapping to the next line when full.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

// MARK: – Mini player

/// In the app's mini player spot while the Défi runs with its screen closed: its track, a
/// flame, play / pause. A tap brings the Défi back.
struct ChallengeMiniPlayer: View {
    @ObservedObject private var store = ChallengeStore.shared
    @ObservedObject private var player = ChallengePlayer.shared
    @ObservedObject private var library = MusicLibrary.shared

    private var track: Track? {
        guard let s = store.session, s.ids.indices.contains(s.index) else { return nil }
        return library.tracksById[s.ids[s.index]]
    }

    var body: some View {
        let s = store.session
        Button { store.isPresented = true } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    if let track {
                        // A new view per track: TrackArtworkView loads its image once.
                        TrackArtworkView(track: track, size: 40).id(track.id)
                    }
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.orange)
                        .frame(width: 18, height: 18)
                        .background(.black.opacity(0.65), in: Circle())
                        .offset(x: 4, y: 4)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "Défi")
                        .font(.subheadline.bold()).foregroundColor(.primary).lineLimit(1)
                    Text("Défi · \(s?.position ?? 0) / \(s?.total ?? 0)")
                        .font(.caption).foregroundStyle(.orange).lineLimit(1)
                }
                Spacer()
                HStack(spacing: 18) {
                    Button { store.goBack() } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.primary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.pressable)
                    .disabled((s?.index ?? 0) == 0)
                    .opacity((s?.index ?? 0) == 0 ? 0.3 : 1)
                    .accessibilityLabel("Morceau précédent du défi")
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.primary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")
                    Button { store.advance() } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.primary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Morceau suivant du défi")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The material sits outside the button: pressed, the button dims its content, and the
        // list showed through a dimmed material.
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.10), radius: 6, y: -1)
        .overlay(alignment: .bottom) { ChallengeMiniProgress(progress: player.progress) }
        .padding(.horizontal, 8).padding(.bottom, 4)
        .accessibilityHint("Rouvre le défi")
    }
}

/// The thin orange line under the Défi's mini player (apart: it moves four times a second).
private struct ChallengeMiniProgress: View {
    @ObservedObject var progress: ChallengeProgress
    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(Color.orange)
                .frame(width: geo.size.width * (progress.duration > 0 ? progress.time / progress.duration : 0),
                       height: 2)
        }
        .frame(height: 2)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: – Summary

private struct ChallengeSummaryView: View {
    let session: ChallengeSession
    @ObservedObject private var store = ChallengeStore.shared

    var body: some View {
        let done = store.doneToday
        let quota = store.quotaToday
        let reachedNow = quota > 0 && done >= quota && session.doneTodayAtStart < quota
        let minutes = max(Int(Date().timeIntervalSince(session.started) / 60), 1)
        let count = session.done.count
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(count) morceau\(count > 1 ? "x" : "") tagué\(count > 1 ? "s" : "")")
                            .font(.title.weight(.bold))
                        StreakBadge(streak: store.streak)
                        HStack(spacing: 10) {
                            Text("\(minutes) min")
                            if session.skipped > 0 {
                                Text("\(session.skipped) passé\(session.skipped > 1 ? "s" : "")")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        if reachedNow {
                            Label("Objectif du jour atteint", systemImage: "checkmark.seal.fill")
                                .font(.headline)
                                .foregroundStyle(.green)
                        }
                    }
                    Spacer(minLength: 0)
                    ZStack {
                        ChallengeRing(done: done, quota: quota)
                        VStack(spacing: 0) {
                            Text("\(done)").font(.title.weight(.bold)).monospacedDigit()
                            Text(quota > 0 ? "sur \(quota)" : "bonus").font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityHidden(true)
                    }
                    .frame(width: 96, height: 96)
                }
                HStack(spacing: 12) {
                    Button { store.start(count: 10) } label: {
                        Text("Encore 10").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button { store.summary = nil } label: {
                        Text("Terminé").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                ChallengeProgressCard()
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Défi")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { CloseChallengeButton() }
        }
    }
}

// MARK: – Progress

/// The whole library and the last two weeks.
private struct ChallengeProgressCard: View {
    @ObservedObject private var store = ChallengeStore.shared

    var body: some View {
        let tagged = store.taggedCount
        let total = store.totalCount
        ChallengeCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bibliothèque").font(.headline)
                        Spacer()
                        Text("\(tagged) / \(total) · \(percent(tagged, total))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(tagged), total: Double(max(total, 1)))
                    Text("Fin prévue le \(store.goalDate.formatted(.dateTime.day().month(.wide).year().locale(fr)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                WeekBars(days: store.data.lastDays(14))
            }
        }
    }

    private func percent(_ a: Int, _ b: Int) -> String {
        guard b > 0 else { return "0 %" }
        let p = Double(a) / Double(b) * 100
        return p < 10 ? String(format: "%.1f %%", p) : "\(Int(p)) %"
    }
}

/// The last two weeks, one bar a day (green when the day's goal was met).
private struct WeekBars: View {
    let days: [ChallengeData.DayCount]

    var body: some View {
        let top = max(days.map { max($0.done, $0.quota ?? 0) }.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 6) {
            Text("14 derniers jours").font(.headline)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days) { d in
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.12))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(d.met ? Color.green : Color.accentColor)
                                .frame(height: CGFloat(d.done) / CGFloat(top) * 56)
                        }
                        .frame(height: 56)
                        Text(d.date.formatted(.dateTime.weekday(.narrow).locale(fr)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(d.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(fr)))
                    .accessibilityValue("\(d.done) tagué\(d.done > 1 ? "s" : "")\(d.met ? ", objectif tenu" : "")")
                }
            }
        }
    }
}

// MARK: – Settings

private struct ChallengeSettingsView: View {
    @ObservedObject private var store = ChallengeStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let months = Binding<Int>(
            get: {
                let cal = Calendar.current
                let m = cal.dateComponents([.month], from: cal.startOfDay(for: .now), to: store.goalDate).month ?? 6
                return min(max(m, 1), 24)
            },
            set: { v in
                let cal = Calendar.current
                store.goalDate = cal.date(byAdding: .month, value: v, to: cal.startOfDay(for: .now)) ?? store.goalDate
            })
        let untagged = store.totalCount - store.taggedCount
        let perDay = store.data.perDay(untagged: untagged)
        NavigationStack {
            Form {
                Section {
                    Stepper(value: months, in: 1...24) {
                        Text("Tout taguer d'ici \(months.wrappedValue) mois").monospacedDigit()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(perDay)").font(.system(size: 34, weight: .bold)).monospacedDigit()
                        Text("morceaux par jour de défi")
                    }
                    .accessibilityElement(children: .combine)
                    Text("\(untagged) à taguer · fin le \(store.goalDate.formatted(.dateTime.day().month(.wide).year().locale(fr)))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Objectif")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Un morceau compte comme tagué avec une énergie et au moins 2 catégories sur 3 parmi Style, Éléments et Situation. Sinon, il revient dans le défi.")
                        if store.data.day().quota != nil {
                            Text("L'objectif d'aujourd'hui est déjà fixé : le nouveau rythme compte à partir de demain.")
                        }
                    }
                }

                Section {
                    HStack(spacing: 6) {
                        // Monday first, as in France.
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                            WeekdayChip(weekday: d, selected: store.weekdays.contains(d)) {
                                var set = store.weekdays
                                if set.contains(d) {
                                    if set.count > 1 { set.remove(d) }
                                } else {
                                    set.insert(d)
                                }
                                store.weekdays = set
                                Haptics.selection()
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Jours de défi")
                } footer: {
                    Text("Les autres jours sont des jours de repos : ils ne cassent pas ta série.")
                }

                Section {
                } footer: {
                    Text("Le défi de l'iPhone a ses propres réglages et son historique. Les morceaux tagués sur le Mac comptent ici après une synchro.")
                }
            }
            .navigationTitle("Réglages du défi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
    }
}

private struct WeekdayChip: View {
    let weekday: Int
    let selected: Bool
    var onTap: () -> Void

    private var names: (short: String, long: String) {
        var cal = Calendar.current
        cal.locale = fr
        return (cal.veryShortWeekdaySymbols[weekday - 1].uppercased(), cal.weekdaySymbols[weekday - 1])
    }

    var body: some View {
        Button(action: onTap) {
            Text(names.short)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(selected ? Color.accentColor : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(names.long)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: – Pieces

private struct ChallengeCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct StreakBadge: View {
    let streak: Int
    var body: some View {
        Label(ChallengeData.streakText(streak), systemImage: "flame.fill")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(streak > 0 ? Color.orange : Color.secondary)
            .accessibilityHint("Jours d'affilée où l'objectif a été tenu. Les jours de repos ne cassent pas la série.")
    }
}
