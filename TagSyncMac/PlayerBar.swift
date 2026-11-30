import SwiftUI

struct PlayerBar: View {
    @Bindable var player = Player.shared
    @State private var scrub: Double?

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                Button { player.previous() } label: { Image(systemName: "backward.fill") }
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                .frame(width: 30)
                Button { player.next() } label: { Image(systemName: "forward.fill") }
            }
            .buttonStyle(.borderless)
            .disabled(player.current == nil)

            if let t = player.current {
                ArtworkView(track: t, iconSize: 14, corner: 4)
                    .frame(width: 36, height: 36)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "Rien en lecture").font(.callout.weight(.medium)).lineLimit(1)
                if let error = player.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(1).help(error)
                } else if let t = player.current {
                    // No empty second line when nothing plays, so "Rien en lecture" stays centred.
                    Text([t.artist, t.bpmText, t.key].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 230, alignment: .leading)

            Text(Track.format(seconds: (scrub ?? player.progress) * player.duration))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Slider(value: Binding(get: { scrub ?? player.progress }, set: { scrub = $0 }),
                   in: 0...1) { editing in
                if !editing, let s = scrub { player.seek(to: s); scrub = nil }
            }
            .controlSize(.small)
            .disabled(player.current == nil)
            Text(Track.format(seconds: player.duration))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            Menu {
                Picker("Démarrer les morceaux à", selection: $player.startFraction) {
                    Text("Début").tag(0.0)
                    Text("25 %").tag(0.25)
                    Text("33 %").tag(0.33)
                    Text("50 %").tag(0.5)
                }
                Toggle("Enchaîner automatiquement", isOn: $player.autoAdvance)
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Options d'écoute")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
