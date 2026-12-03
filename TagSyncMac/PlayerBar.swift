import SwiftUI

struct PlayerBar: View {
    @Bindable var player = Player.shared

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
                    .draggable(t.id) { DragPreview(track: t) }   // drop it on a set in the sidebar
                    .help("Glisse la pochette sur un set pour l'y ajouter")
            }

            // Same width for every track, so the waveform never moves; longer text scrolls.
            VStack(alignment: .leading, spacing: 1) {
                Marquee(text: player.current?.title ?? "Rien en lecture", font: .callout.weight(.medium))
                if let error = player.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(1).help(error)
                } else if let t = player.current {
                    // No empty second line when nothing plays, so "Rien en lecture" stays centred.
                    Marquee(text: [t.artist, t.bpmText, t.key].filter { !$0.isEmpty }.joined(separator: " · "),
                            font: .caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 130, alignment: .leading)

            if let t = player.current { AddToSetButton(trackId: t.id) }

            Text(Track.format(seconds: player.progress * player.duration))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 36)
            WaveformBar(track: player.current, progress: player.progress) { player.seek(to: $0) }
                .frame(height: 42)
                .disabled(player.current == nil)
            Text(Track.format(seconds: player.duration))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 36)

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
        .themeBar(Theme.shared.current.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// One line of text; when it doesn't fit it scrolls in a loop, with a pause at each turn.
private struct Marquee: View {
    let text: String
    let font: Font
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let gap: CGFloat = 32, speed: CGFloat = 28, pause: Double = 2

    private var scrolls: Bool { !reduceMotion && boxWidth > 0 && textWidth > boxWidth + 0.5 }

    var body: some View {
        // The (hidden) truncated text sets the height; the moving copies are drawn over it.
        Text(text).font(font).lineLimit(1)
            .opacity(scrolls ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .background {
                Text(text).font(font).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        HStack(spacing: gap) {
                            Text(text).font(font).lineLimit(1).fixedSize()
                            Text(text).font(font).lineLimit(1).fixedSize()
                        }
                        .offset(x: offset(at: context.date))
                    }
                    .frame(width: boxWidth, alignment: .leading)
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            .onChange(of: text) { start = Date() }
    }

    private func offset(at date: Date) -> CGFloat {
        let travel = textWidth + gap
        let cycle = pause + Double(travel / speed)
        let t = max(date.timeIntervalSince(start), 0).truncatingRemainder(dividingBy: cycle)
        return t < pause ? 0 : -CGFloat(t - pause) * speed
    }
}
