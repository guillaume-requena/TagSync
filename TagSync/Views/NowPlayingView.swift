import SwiftUI
import MediaPlayer

struct NowPlayingView: View {
    @ObservedObject private var player   = PlayerController.shared
    @ObservedObject private var progress = PlaybackProgress.shared
    @ObservedObject private var tagStore = TagStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Int     = 0
    @State private var dragOffset: CGFloat  = 0
    @State private var showTagSheet         = false
    @State private var dragFraction: Double? = nil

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

    // Drag gesture for dismissing — safe to put on non-scroll views.
    // Only commits when motion is clearly downward (height > |width|).
    private var dismissDrag: some Gesture {
        DragGesture()
            .onChanged { v in
                guard v.translation.height > 0 else { return }
                dragOffset = v.translation.height
            }
            .onEnded { v in
                if v.translation.height > 120 {
                    dismiss()
                } else {
                    withAnimation(.spring()) { dragOffset = 0 }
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
        .offset(y: max(0, dragOffset))
        .presentationBackground(.clear)
    }

    // MARK: – Player tab

    var playerTab: some View {
        VStack(spacing: 0) {

            // Artwork lives OUTSIDE the ScrollView so dismissDrag has
            // no scroll gesture to fight with.
            artworkView
                .padding(.horizontal, 40)
                .padding(.bottom, 24)
                .gesture(dismissDrag)

            // Everything else can scroll on small screens.
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {

                    // Title + artist + badges
                    VStack(spacing: 8) {
                        Text(player.nowPlayingTitle)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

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
                            }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 28)
                    .sheet(isPresented: $showTagSheet) {
                        if let track = nowPlayingTrack {
                            NavigationView { TrackTagView(track: track) }
                        }
                    }

                    // Progress bar
                    VStack(spacing: 6) {
                        Slider(
                            value: Binding(
                                get: {
                                    dragFraction ?? (progress.duration > 0
                                        ? progress.currentTime / progress.duration : 0)
                                },
                                set: { dragFraction = $0 }
                            ),
                            in: 0...1,
                            onEditingChanged: { editing in
                                if !editing, let f = dragFraction {
                                    progress.seek(to: f)
                                    dragFraction = nil
                                }
                            }
                        )
                        .accentColor(.primary)

                        HStack {
                            let displayTime = dragFraction.map { $0 * progress.duration } ?? progress.currentTime
                            Text(formatTime(displayTime))
                            Spacer()
                            Text(formatTime(progress.duration))
                        }
                        .font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)

                    // Playback controls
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
                    .padding(.bottom, 32)

                    // Up Next pill
                    if !player.upNextQueue.isEmpty {
                        Button { withAnimation { selectedTab = 1 } } label: {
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
                        .padding(.bottom, 24)
                    }

                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: – Up Next tab

    var upNextTab: some View {
        Group {
            if player.upNextQueue.isEmpty {
                VStack(spacing: 20) {
                    Spacer()
                    Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        .font(.system(size: 48)).foregroundColor(.orange.opacity(0.5))
                    Text("Up Next is empty").font(.title3.bold())
                    Text("Swipe right on any track in the\nlibrary to add it to the queue.")
                        .font(.body).multilineTextAlignment(.center).foregroundColor(.secondary)
                    Spacer()
                }
                .padding(32)
            } else {
                List {
                    ForEach(player.upNextQueue) { track in
                        HStack(spacing: 12) {
                            TrackArtworkView(track: track, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title).font(.body).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                            let key = tagStore.tags(for: track.id).key
                            if !key.isEmpty { CamelotBadge(keyString: key) }
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { player.removeFromUpNext(at: $0) }
                }
                .listStyle(.plain)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) { EditButton() }
                }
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
}
