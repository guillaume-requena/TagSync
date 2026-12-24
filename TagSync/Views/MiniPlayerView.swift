import SwiftUI
import MediaPlayer

struct MiniPlayerView: View {
    @ObservedObject private var player   = PlayerController.shared
    @ObservedObject private var progress = PlaybackProgress.shared
    @ObservedObject private var tagStore = TagStore.shared

    private var nowPlayingBPM: Double? {
        let id = player.nowPlayingTrackID
        guard !id.isEmpty else { return nil }
        // Try library track first, fall back to stored tag
        let track = MusicLibrary.shared.tracksById[id]
        let bpm = (track?.bpm ?? 0) > 0 ? track!.bpm : tagStore.tags(for: id).bpm
        return bpm > 0 ? bpm : nil
    }

    @ObservedObject private var challenge = ChallengeStore.shared

    var body: some View {
        // The Défi goes on with its screen closed: its track here, with a flame, instead.
        if challenge.runsInBackground {
            ChallengeMiniPlayer()
        } else {
            appPlayer
        }
    }

    private var appPlayer: some View {
        Button { player.showNowPlaying = true } label: {
            HStack(spacing: 12) {
                artworkView
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(player.nowPlayingTitle)
                        .font(.subheadline.bold()).foregroundColor(.primary).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(player.nowPlayingArtist)
                            .font(.caption).foregroundColor(.secondary).lineLimit(1)
                        if let bpm = nowPlayingBPM {
                            Text("·").font(.caption).foregroundColor(.secondary)
                            Text("\(Int(bpm.rounded())) BPM")
                                .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        }
                    }
                }

                Spacer()

                HStack(spacing: 18) {
                    ControlButton(icon: "backward.fill")                          { player.skipToPrevious()  }
                    ControlButton(icon: player.isPlaying ? "pause.fill" : "play.fill", fontSize: 20)
                                                                                  { player.togglePlayPause() }
                    ControlButton(icon: "forward.fill")                           { player.skipToNext()      }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.10), radius: 6, y: -1)
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: geo.size.width * progressFraction, height: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 2)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).padding(.bottom, 4)
        // ⚠️ fullScreenCover is on MainTabView, NOT here — avoids "presentation in progress" conflict
    }

    var artworkView: some View {
        Group {
            if let item   = MPMusicPlayerController.applicationMusicPlayer.nowPlayingItem,
               let aw     = item.artwork,
               let image  = aw.image(at: CGSize(width: 80, height: 80)) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.accentColor.opacity(0.15)
                    Image(systemName: "music.note").foregroundColor(.accentColor).font(.system(size: 16))
                }
            }
        }
    }

    private var progressFraction: Double {
        guard progress.duration > 0 else { return 0 }
        return progress.currentTime / progress.duration
    }
}

private struct ControlButton: View {
    let icon: String
    var fontSize: CGFloat = 16
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: fontSize))
                .foregroundColor(.primary).frame(width: 28, height: 28)
        }
        .buttonStyle(.pressable)
    }
}
