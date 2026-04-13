import SwiftUI

/// Compact Spotify-style row — no NavigationLink arrow.
/// Tapping the left side plays the track; the tag icon opens the tag editor.
/// No @ObservedObject — all data passed as plain values from parent.
struct TrackRowView: View {
    let track:           Track
    let queue:           [Track]
    let tags:            TrackTags
    let isCurrentTrack:  Bool
    let isPlaying:       Bool
    var keyCompatibility: CamelotKey.Compatibility = .none
    let onTagTap:        () -> Void

    var body: some View {
        HStack(spacing: 10) {

            // ── Play button (left) ─────────────────────────────────────────
            Button {
                if isCurrentTrack { PlayerController.shared.togglePlayPause() }
                else              { PlayerController.shared.play(track: track, in: queue) }
            } label: {
                HStack(spacing: 10) {
                    // Artwork with playing overlay
                    ZStack {
                        TrackArtworkView(track: track, size: 42)
                        if isCurrentTrack {
                            RoundedRectangle(cornerRadius: 42 * 0.18)
                                .fill(.black.opacity(0.45))
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .frame(width: 42, height: 42)

                    // Title + subtitle
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.callout)
                            .lineLimit(1)
                            .foregroundColor(isCurrentTrack ? .accentColor : .primary)

                        HStack(spacing: 4) {
                            Text(track.artist)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)

                            let displayBpm = track.bpm > 0 ? track.bpm : tags.bpm
                            if displayBpm > 0 {
                                Text("·").font(.caption).foregroundColor(.secondary)
                                Text("\(Int(displayBpm.rounded())) BPM")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }

                            if !tags.key.isEmpty {
                                Text("·").font(.caption).foregroundColor(.secondary)
                                keyLabel
                            }
                        }

                        // Tag chips (compact, only when tagged)
                        if !allSelectedTags.isEmpty {
                            tagChips
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // ── Right: rating + tag icon ───────────────────────────────────
            VStack(alignment: .trailing, spacing: 5) {
                // Stars
                let displayRating = tags.rating > 0 ? tags.rating : track.libraryRating
                if displayRating > 0 {
                    HStack(spacing: 1) {
                        ForEach(1...5, id: \.self) { star in
                            Image(systemName: star <= displayRating ? "star.fill" : "star")
                                .font(.system(size: 7))
                                .foregroundColor(star <= displayRating ? .yellow : Color(.systemGray5))
                        }
                    }
                }

                // Tag icon — tap to open tag editor
                Button(action: onTagTap) {
                    Image(systemName: tags.isEmpty ? "tag" : "tag.fill")
                        .font(.system(size: 14))
                        .foregroundColor(tags.isEmpty ? Color(.systemGray3) : .accentColor)
                }
                .buttonStyle(.plain)
            }
            .frame(width: 36, alignment: .trailing)
        }
        .padding(.vertical, 5)
    }

    // MARK: – Key label

    @ViewBuilder
    private var keyLabel: some View {
        if keyCompatibility == .perfect || keyCompatibility == .compatible {
            CamelotBadge(
                keyString: tags.key,
                compatibility: keyCompatibility,
                isCurrentKey: isCurrentTrack
            )
        } else {
            Text(tags.key)
                .font(.caption.monospacedDigit().bold())
                .foregroundColor(isCurrentTrack ? .accentColor : .secondary)
        }
    }

    // MARK: – Tag chips

    private var tagChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(allSelectedTags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .foregroundColor(.accentColor)
                        .clipShape(Capsule())
                }
            }
        }
        .frame(height: 18)
    }

    private var allSelectedTags: [String] {
        tags.energy.sorted() + tags.style.sorted() + tags.components.sorted() + tags.situation.sorted()
    }
}
