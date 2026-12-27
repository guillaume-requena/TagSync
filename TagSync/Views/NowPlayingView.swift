import SwiftUI
import MediaPlayer

struct NowPlayingView: View {
    @ObservedObject private var player   = PlayerController.shared
    @ObservedObject private var progress = PlaybackProgress.shared
    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var waveforms = WaveformCache.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Int      = 0
    @State private var dragOffset: CGFloat   = 0
    @State private var showTagSheet          = false
    @State private var showMatchSheet        = false
    @State private var showPlaylistSheet     = false
    @State private var matches: [TrackMatch] = []
    @State private var dragFraction: Double? = nil
    @State private var artworkSwipeOffset: CGFloat = 0
    /// A swipe's skip under way: the artwork is flying out and the next one comes in.
    @State private var skipping = false
    // nil = undecided, true = locked horizontal, false = locked vertical
    @State private var artworkDragAxis: Bool? = nil
    /// The track the trash button was touched for, while the confirmation is up. Kept apart
    /// from the playing track so a track ending meanwhile doesn't change what gets deleted.
    @State private var trashCandidate: Track? = nil

    private var nowPlayingTrack: Track? {
        MusicLibrary.shared.tracksById[player.nowPlayingTrackID]
    }
    private var nowPlayingBPM: Double? {
        guard !player.nowPlayingTrackID.isEmpty else { return nil }
        let bpm = (nowPlayingTrack?.bpm ?? 0) > 0
            ? nowPlayingTrack!.bpm
            : tagStore.tags(for: player.nowPlayingTrackID).bpm
        return bpm > 0 ? bpm : nil
    }

    // Combined drag for the artwork area.
    // Direction is locked on first significant movement so horizontal and vertical
    // are fully mutually exclusive — no interference between skip and dismiss.
    // A swipe counts by where it would land, not only how far the finger went: a short,
    // quick flick skips just like a long drag. The motion after release starts at the
    // finger's speed.
    private var artworkDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if artworkDragAxis == nil {
                    artworkDragAxis = abs(v.translation.width) > abs(v.translation.height)
                }
                if artworkDragAxis == true {
                    artworkSwipeOffset = v.translation.width
                } else {
                    dragOffset = followDown(v.translation.height)
                }
            }
            .onEnded { v in
                defer { artworkDragAxis = nil }
                if artworkDragAxis == true {
                    endSkip(v)
                } else {
                    endDismiss(v)
                }
            }
    }

    // Drag gesture for dismissing — safe to put on non-scroll views.
    private var dismissDrag: some Gesture {
        DragGesture()
            .onChanged { v in dragOffset = followDown(v.translation.height) }
            .onEnded { v in endDismiss(v) }
    }

    /// Down: 1:1 with the finger. Up: a little give, resisting more the further it goes.
    private func followDown(_ h: CGFloat) -> CGFloat {
        h >= 0 ? h : Motion.rubberBand(h, dimension: 300)
    }

    private func endSkip(_ v: DragGesture.Value) {
        let width = UIScreen.main.bounds.width
        let x = v.translation.width
        let landing = v.predictedEndTranslation.width
        let speed = Motion.velocity(v).width
        // Committed: dragged past a third of the screen, or flicked far enough to get past half.
        if abs(x) > width / 3 || abs(landing) > width / 2 {
            let target: CGFloat = (landing != 0 ? landing : x) > 0 ? width * 1.5 : -width * 1.5
            Haptics.commit()
            withAnimation(Motion.handoff(velocity: speed, from: x, to: target, response: 0.3)) {
                artworkSwipeOffset = target
            }
            if target > 0 { player.skipToPrevious() } else { player.skipToNext() }
            // The next artwork comes in from the other side, on the same path: a carousel.
            skipping = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { artworkSwipeOffset = -target / 1.5 }
                // Next run loop, so the jump to the other side is drawn before the spring.
                DispatchQueue.main.async {
                    withAnimation(Motion.standard) { artworkSwipeOffset = 0 }
                    skipping = false
                }
            }
        } else {
            withAnimation(Motion.handoff(velocity: speed, from: x, to: 0, damping: 0.82)) {
                artworkSwipeOffset = 0
            }
        }
    }

    private func endDismiss(_ v: DragGesture.Value) {
        let y = v.translation.height
        // Pulled far enough, or flicked down.
        if y > 120 || (v.predictedEndTranslation.height > 260 && y > 20) {
            // The window carries on from the finger, at its speed, to below the screen; only
            // then is the cover closed, without the system's own slide. That slide started again
            // from the top at its own pace, which made the window stall and jump on release.
            let height = UIScreen.main.bounds.height
            withAnimation(Motion.handoff(velocity: Motion.velocity(v).height, from: y, to: height,
                                         response: 0.3)) {
                dragOffset = height
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { player.showNowPlaying = false }
            }
        } else {
            withAnimation(Motion.handoff(velocity: Motion.velocity(v).height, from: y, to: 0, damping: 0.82)) {
                dragOffset = 0
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {

            // ── Top bar: handle + header + tab picker ──────────────────────
            // This block is not scrollable → safe to attach dismissDrag directly.
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(.systemGray4))
                    .frame(width: 40, height: 5)
                    .padding(.top, 12).padding(.bottom, 8)

                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.title3.bold()).foregroundColor(.primary)
                    }
                    Spacer()
                    Text(selectedTab == 0 ? "Now Playing" : "Up Next")
                        .font(.headline)
                    Spacer()
                    // Invisible balance element
                    Image(systemName: "chevron.down").font(.title3.bold()).opacity(0)
                }
                .padding(.horizontal, 24).padding(.bottom, 12)

                Picker("", selection: $selectedTab) {
                    Text("Player").tag(0)
                    Text("Up Next").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
            .gesture(dismissDrag)

            if selectedTab == 0 { playerTab } else { upNextTab }
        }
        .background(.regularMaterial)
        .offset(y: dragOffset)
        .presentationBackground(.clear)
        .onChange(of: player.nowPlayingTrackID) { _ in
            // Clear any stale drag fraction so the slider resets to 0 on track change.
            // Without this, a fraction left over from an interrupted drag (e.g. opening
            // the tag sheet mid-scrub) persists and shows the wrong position on the
            // next track even though the audio correctly starts from 0.
            dragFraction = nil
            if !skipping { withAnimation(.none) { artworkSwipeOffset = 0 } }
            loadWaveforms()
        }
        .onAppear { loadWaveforms() }
        // The track after this one can change while it plays (added to À suivre, list changed).
        .onChange(of: player.upNextQueue.first?.id) { _ in loadWaveforms() }
        .onChange(of: player.laterInList.first?.id) { _ in loadWaveforms() }
    }

    /// The playing track's waveform, then the next one's in the background, so Next shows its
    /// waveform at once most of the time.
    private func loadWaveforms() {
        if let now = nowPlayingTrack { waveforms.load(now) }
        if let next = player.upNextQueue.first ?? player.laterInList.first {
            waveforms.load(next, soon: false)
        }
    }

    // MARK: – Player tab
    // Fixed layout — controls never move regardless of title length.
    // Long titles scroll as a marquee instead of wrapping.

    var playerTab: some View {
        VStack(spacing: 0) {

            artworkView
                .padding(.horizontal, 40)
                .padding(.bottom, 28)
                .offset(x: artworkSwipeOffset)
                .gesture(artworkDrag)

            // ── Track info (fixed, single-line each) ──────────────────────
            VStack(spacing: 6) {
                MarqueeText(text: player.nowPlayingTitle, font: .title2.bold())
                    .frame(height: 32)
                    .id(player.nowPlayingTrackID)

                Text(player.nowPlayingArtist)
                    .font(.title3).foregroundColor(.secondary).lineLimit(1)

                HStack(spacing: 10) {
                    let currentKey = tagStore.tags(for: player.nowPlayingTrackID).key
                    if !currentKey.isEmpty {
                        CamelotBadge(keyString: currentKey, compatibility: .none, isCurrentKey: true)
                    }
                    if let bpm = nowPlayingBPM {
                        Text("\(Int(bpm.rounded())) BPM")
                            .font(.caption.monospacedDigit().bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color(.systemGray5))
                            .foregroundColor(.primary)
                            .clipShape(Capsule())
                    }
                    if let track = nowPlayingTrack {
                        Button { showTagSheet = true } label: {
                            Image(systemName: tagStore.tags(for: track.id).isEmpty ? "tag" : "tag.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(tagStore.tags(for: track.id).isEmpty
                                            ? Color(.systemGray5) : Color.accentColor.opacity(0.2))
                                .foregroundColor(tagStore.tags(for: track.id).isEmpty
                                                 ? .secondary : .accentColor)
                                .clipShape(Capsule())
                        }
                        Button { showPlaylistSheet = true } label: {
                            Image(systemName: "music.note.list")
                                .font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color(.systemGray5))
                                .foregroundColor(.primary)
                                .clipShape(Capsule())
                        }
                        Button {
                            matches = computeMatches(for: track)
                            showMatchSheet = true
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color(.systemGray5))
                                .foregroundColor(.primary)
                                .clipShape(Capsule())
                        }
                        // Same as the swipe in the lists: to the trash, then the next track.
                        // Asked first, since the track playing is one touch away from the controls.
                        Button { trashCandidate = track } label: {
                            Image(systemName: "trash")
                                .font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.red.opacity(0.15))
                                .foregroundColor(.red)
                                .clipShape(Capsule())
                        }
                        .accessibilityLabel("Mettre à la corbeille")
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 32)

            Spacer(minLength: 12)

            // ── Progress: the waveform ────────────────────────────────────
            // Touch or drag it to move in the track, as in the Défi. Flat grey bars stand in
            // while it is worked out, or for a file the phone can't read.
            VStack(spacing: 6) {
                GeometryReader { geo in
                    WaveformBars(levels: waveforms.bars(for: player.nowPlayingTrackID),
                                 fraction: dragFraction ?? (progress.duration > 0
                                     ? progress.currentTime / progress.duration : 0),
                                 placeholderCount: WaveformCache.bars)
                        .contentShape(Rectangle())
                        // The cursor sits under the finger: no animation catching up behind it.
                        .transaction { $0.animation = nil }
                        // Follows the finger from the first touch; the track moves on release.
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                dragFraction = min(max(v.location.x / max(geo.size.width, 1), 0), 1)
                            }
                            .onEnded { _ in
                                if let f = dragFraction { progress.seek(to: f) }
                                dragFraction = nil
                            })
                }
                .frame(height: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Position dans le morceau")
                .accessibilityValue(formatTime(progress.currentTime))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: progress.skip(by: 10)
                    case .decrement: progress.skip(by: -10)
                    @unknown default: break
                    }
                }

                HStack {
                    let displayTime = dragFraction.map { $0 * progress.duration } ?? progress.currentTime
                    Text(formatTime(displayTime))
                    Spacer()
                    Text(formatTime(progress.duration))
                }
                .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 28)

            // ── Playback controls (always at the same position) ───────────
            HStack(spacing: 20) {
                Button { player.skipToPrevious() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 24)).foregroundColor(.primary)
                }
                Button { progress.skip(by: -10) } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 28)).foregroundColor(.primary)
                }
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 72)).foregroundColor(.primary)
                }
                .animation(.easeInOut(duration: 0.15), value: player.isPlaying)
                Button { progress.skip(by: 10) } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 28)).foregroundColor(.primary)
                }
                Button { player.skipToNext() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 24)).foregroundColor(.primary)
                }
            }
            // Each control answers on touch-down.
            .buttonStyle(.pressable)
            .padding(.bottom, 28)

            // ── Up Next pill ──────────────────────────────────────────────
            if !player.upNextQueue.isEmpty {
                Button { withAnimation(Motion.standard) { selectedTab = 1 } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        Text("\(player.upNextQueue.count) track\(player.upNextQueue.count == 1 ? "" : "s") up next")
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Color.orange.opacity(0.15))
                    .foregroundColor(.orange)
                    .clipShape(Capsule())
                }
                .padding(.bottom, 20)
            }
        }
        .sheet(isPresented: $showPlaylistSheet) {
            if let track = nowPlayingTrack {
                PlaylistSelectorSheet(trackID: track.id)
            }
        }
        .sheet(isPresented: $showTagSheet) {
            if let track = nowPlayingTrack {
                NavigationView { TrackTagView(track: track) }
                    // Swipe left/right to skip to next/previous while the sheet is open.
                    // The ScrollView inside scrolls vertically so horizontal swipes are free.
                    // Threshold: horizontal must outweigh vertical by 1.5× and exceed 60 pts.
                    .gesture(
                        DragGesture(minimumDistance: 30)
                            .onEnded { v in
                                let h = v.translation.width
                                let vv = v.translation.height
                                guard abs(h) > abs(vv) * 1.5, abs(h) > 60 else { return }
                                if h < 0 { player.skipToNext() }
                                else     { player.skipToPrevious() }
                            }
                    )
            }
        }
        .sheet(isPresented: $showMatchSheet) {
            TrackMatchSheet(matches: matches, currentTrackID: player.nowPlayingTrackID)
        }
        // An alert, in the middle of the screen: recent iOS shows a confirmation dialog as a
        // bubble pointing at its button, which here landed at the top, over the artwork.
        .alert("Mettre « \(trashCandidate?.title ?? "") » à la corbeille ?",
               isPresented: Binding(get: { trashCandidate != nil },
                                    set: { if !$0 { trashCandidate = nil } }),
               presenting: trashCandidate) { track in
            Button("Supprimer", role: .destructive) {
                PhoneTrash.shared.add(track)
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("Il passe au morceau suivant. Il ira dans la corbeille du Mac à la prochaine synchro ; d'ici là, tu peux le remettre.")
        }
    }

    // MARK: – Up Next tab

    /// « À suivre », as on the Mac and in Spotify: the track playing, the tracks you added,
    /// then the rest of the list the player is walking through.
    var upNextTab: some View {
        Group {
            if !player.isActive && player.upNextQueue.isEmpty {
                VStack(spacing: 20) {
                    Spacer()
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .font(.system(size: 48)).foregroundColor(.orange.opacity(0.5))
                    Text("Rien en lecture").font(.title3.bold())
                    Text("Lance un morceau, ou glisse un morceau\nvers la droite pour l'ajouter à la file.")
                        .font(.body).multilineTextAlignment(.center).foregroundColor(.secondary)
                    Spacer()
                }
                .padding(32)
            } else {
                List {
                    if let now = nowPlayingTrack {
                        Section("En lecture") {
                            QueueRow(track: now, keyString: tagStore.tags(for: now.id).key, isPlaying: true)
                        }
                    }
                    if !player.upNextQueue.isEmpty {
                        Section("Ajoutés par toi") {
                            ForEach(player.upNextQueue) { track in
                                QueueRow(track: track, keyString: tagStore.tags(for: track.id).key)
                            }
                            .onDelete { player.removeFromUpNext(at: $0) }
                            .onMove { player.moveUpNext(from: $0, to: $1) }
                        }
                    }
                    if !player.laterInList.isEmpty {
                        Section("Puis, dans la liste") {
                            ForEach(player.laterInList) { track in
                                Button { player.jump(toLater: track) } label: {
                                    QueueRow(track: track, keyString: tagStore.tags(for: track.id).key)
                                }
                                .buttonStyle(.pressable)
                                .accessibilityHint("Lire maintenant")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .animation(Motion.standard, value: player.nowPlayingTrackID)
            }
        }
    }

    // MARK: – Artwork

    var artworkView: some View {
        Group {
            if let item    = MPMusicPlayerController.applicationMusicPlayer.nowPlayingItem,
               let artwork = item.artwork,
               let image   = artwork.image(at: CGSize(width: 500, height: 500)) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 20).fill(Color.accentColor.opacity(0.15))
                    Image(systemName: "music.note").font(.system(size: 80))
                        .foregroundColor(.accentColor.opacity(0.6))
                }
                .aspectRatio(1, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
        .id(player.nowPlayingTrackID)
    }

    private func formatTime(_ t: TimeInterval) -> String {
        guard t.isFinite && t >= 0 else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: – Match computation

    private func computeMatches(for current: Track) -> [TrackMatch] {
        let ct      = tagStore.tags(for: current.id)
        let cTags   = ct.energy.union(ct.style).union(ct.components).union(ct.situation)
        let cKey    = CamelotKey(ct.key)
        let cBPM    = current.bpm > 0 ? current.bpm : ct.bpm

        var results: [TrackMatch] = []

        for track in MusicLibrary.shared.tracks {
            guard track.id != current.id else { continue }
            let tt    = tagStore.tags(for: track.id)
            let tTags = tt.energy.union(tt.style).union(tt.components).union(tt.situation)

            // ── Tag overlap ───────────────────────────────────────────────
            let shared = cTags.intersection(tTags)
            let tagScore = Double(shared.count) * 10

            // ── Key compatibility ─────────────────────────────────────────
            var keyCompat: CamelotKey.Compatibility = .none
            var keyScore: Double = 0
            if let ck = cKey, let tk = CamelotKey(tt.key) {
                keyCompat = ck.compatibility(with: tk)
                switch keyCompat {
                case .perfect:     keyScore = 15
                case .compatible:  keyScore = 10
                case .energyBoost: keyScore = 5
                case .none:        keyScore = 0
                }
            }

            // ── BPM proximity (also considers half/double tempo) ──────────
            let tBPM = track.bpm > 0 ? track.bpm : tt.bpm
            var bpmDelta: Double = -1
            var bpmScore: Double = 0
            if cBPM > 0 && tBPM > 0 {
                let delta = [tBPM, tBPM * 2, tBPM / 2].map { abs(cBPM - $0) }.min()!
                bpmDelta  = delta
                let pct   = delta / cBPM
                if      pct < 0.02 { bpmScore = 10 }
                else if pct < 0.05 { bpmScore =  6 }
                else if pct < 0.10 { bpmScore =  3 }
            }

            let total = tagScore + keyScore + bpmScore
            guard total > 0 else { continue }

            results.append(TrackMatch(
                track:          track,
                sharedTags:     shared.sorted(),
                keyCompatibility: keyCompat,
                bpmDelta:       bpmDelta,
                score:          total
            ))
        }

        return Array(results.sorted { $0.score > $1.score }.prefix(5))
    }
}

// MARK: – Track match model

private struct TrackMatch: Identifiable {
    let track: Track
    let sharedTags: [String]
    let keyCompatibility: CamelotKey.Compatibility
    let bpmDelta: Double   // best BPM delta (after half/double); -1 if unknown
    let score: Double

    var id: String { track.id }
}

// MARK: – À suivre row

private struct QueueRow: View {
    let track: Track
    let keyString: String
    var isPlaying = false

    var body: some View {
        HStack(spacing: 12) {
            TrackArtworkView(track: track, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(isPlaying ? .semibold : .regular))
                    .foregroundColor(isPlaying ? .accentColor : .primary)
                    .lineLimit(1)
                Text(track.shownBPM > 0 ? "\(track.artist) · \(Int(track.shownBPM.rounded())) BPM" : track.artist)
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            if !keyString.isEmpty { CamelotBadge(keyString: keyString) }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: – Match results sheet

private struct TrackMatchSheet: View {
    let matches: [TrackMatch]
    let currentTrackID: String

    @ObservedObject private var player   = PlayerController.shared
    @ObservedObject private var tagStore = TagStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Group {
                if matches.isEmpty {
                    VStack(spacing: 16) {
                        Spacer()
                        Image(systemName: "sparkles")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary.opacity(0.4))
                        Text("No matches found")
                            .font(.title3.bold())
                        Text("Tag this track first so the algorithm\nhas something to match against.")
                            .font(.body)
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(32)
                } else {
                    List(matches) { match in
                        MatchRow(match: match)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    PlayerController.shared.addToUpNext(match.track)
                                } label: {
                                    Label("Next Up", systemImage: "text.line.first.and.arrowtriangle.forward")
                                }
                                .tint(.orange)
                            }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Top Matches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MatchRow: View {
    let match: TrackMatch
    @ObservedObject private var player   = PlayerController.shared
    @ObservedObject private var tagStore = TagStore.shared

    var body: some View {
        HStack(spacing: 12) {
            TrackArtworkView(track: match.track, size: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(match.track.title)
                    .font(.body).lineLimit(1)
                Text(match.track.artist)
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)

                // Shared tag chips
                if !match.sharedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(match.sharedTags, id: \.self) { tag in
                                Text(tag)
                                    .font(.caption2)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.green.opacity(0.15))
                                    .foregroundColor(.green)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            // Right column: key badge + BPM delta
            VStack(alignment: .trailing, spacing: 4) {
                let key = tagStore.tags(for: match.track.id).key
                if !key.isEmpty {
                    CamelotBadge(keyString: key, compatibility: match.keyCompatibility)
                }
                if match.bpmDelta >= 0 {
                    Text(bpmLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var bpmLabel: String {
        if match.bpmDelta < 0.5 { return "≈ BPM" }
        return String(format: "±%.0f BPM", match.bpmDelta)
    }
}

// MARK: – Marquee text
//
// Also used by the tags sheet. The parent must supply .id(trackID) so SwiftUI destroys and recreates
// this view on each track change. That resets all @State to defaults
// (offset = 0) and fires .onAppear fresh, with no bleed-over from the
// previous track's running task.

struct MarqueeText: View {
    let text: String
    let font: Font
    var speed: CGFloat = 38   // pts / second

    @State private var offset: CGFloat = 0
    @State private var overflow: CGFloat = 0
    @State private var scrollTask: Task<Void, Never>? = nil

    var body: some View {
        // Base text (hidden when marquee is active) — sets the row height.
        Text(text)
            .font(font)
            .lineLimit(1)
            .opacity(overflow > 4 ? 0 : 1)
            .overlay(
                GeometryReader { outer in
                    Text(text)
                        .font(font)
                        .lineLimit(1)
                        .fixedSize()          // lets text exceed the container width
                        .offset(x: offset)
                        .background(
                            GeometryReader { inner in
                                Color.clear
                                    .onAppear { measure(inner.size.width, outer.size.width) }
                            }
                        )
                }
                .clipped()
                .opacity(overflow > 4 ? 1 : 0)
            )
            .onDisappear { scrollTask?.cancel() }
    }

    private func measure(_ textW: CGFloat, _ containerW: CGFloat) {
        scrollTask?.cancel()
        overflow = max(0, textW - containerW)
        guard overflow > 4 else { return }

        // Capture overflow as a local constant so the Task closure is not
        // sensitive to future state mutations.
        let ov  = overflow
        let dur = Double(ov / speed)
        scrollTask = Task { @MainActor in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 1_800_000_000)   // 1.8 s pause at start
                    withAnimation(.linear(duration: dur)) { offset = -ov }
                    try await Task.sleep(nanoseconds: UInt64((dur + 0.8) * 1_000_000_000))
                    withAnimation(.easeIn(duration: 0.4)) { offset = 0 }
                    try await Task.sleep(nanoseconds: 500_000_000)     // ease-back + pause
                } catch { return }   // cancelled → exit cleanly
            }
        }
    }
}
