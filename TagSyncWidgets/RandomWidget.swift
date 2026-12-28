import AppIntents
import SwiftUI
import WidgetKit

// MARK: – Timeline

struct RandomEntry: TimelineEntry {
    let date: Date
    let targetBPM: Int
    let nowPlaying: WidgetShared.NowPlaying?
    let artwork: UIImage?
}

struct RandomProvider: TimelineProvider {
    func placeholder(in context: Context) -> RandomEntry {
        RandomEntry(date: .now, targetBPM: WidgetShared.defaultBPM,
                    nowPlaying: .init(id: "", title: "Titre du morceau", artist: "Artiste",
                                      bpm: 130, isPlaying: true),
                    artwork: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (RandomEntry) -> Void) {
        completion(context.isPreview && WidgetShared.readNowPlaying() == nil
                   ? placeholder(in: context) : currentEntry())
    }

    /// No schedule: the app asks for a redraw when the track or the play state changes,
    /// and a widget redraws by itself after one of its buttons.
    func getTimeline(in context: Context, completion: @escaping (Timeline<RandomEntry>) -> Void) {
        completion(Timeline(entries: [currentEntry()], policy: .never))
    }

    private func currentEntry() -> RandomEntry {
        let artwork = WidgetShared.artworkURL.flatMap { UIImage(contentsOfFile: $0.path) }
        return RandomEntry(date: .now, targetBPM: WidgetShared.targetBPM,
                           nowPlaying: WidgetShared.readNowPlaying(), artwork: artwork)
    }
}

// MARK: – Widget

struct RandomWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.randomKind, provider: RandomProvider()) { entry in
            RandomWidgetView(entry: entry)
        }
        .configurationDisplayName("Au hasard")
        .description("Un morceau au hasard autour de ton tempo, réglable avec − et +. Le dé en relance un autre.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct RandomWidgetView: View {
    let entry: RandomEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:    CircularView(entry: entry)
        case .accessoryRectangular: RectangularView(entry: entry)
        case .systemMedium:         MediumView(entry: entry)
        default:                    SmallView(entry: entry)
        }
    }
}

// MARK: – Pieces

private extension View {
    /// The "dice.fill" symbol's two dice sit a little up and left in its own box (measured on
    /// the device, about 3% of the font size): moved back so the pair is centred in a circle.
    func dieCentred(_ fontSize: CGFloat) -> some View {
        offset(x: fontSize * 0.029, y: fontSize * 0.029)
    }
}

/// The re-roll button: a die, since it draws another track at random.
private struct RerollButton: View {
    let bpm: Int
    var size: CGFloat = 38

    var body: some View {
        Button(intent: PlayRandomIntent(bpm: bpm)) {
            Image(systemName: "dice.fill")
                .font(.system(size: size * 0.45, weight: .semibold))
                .dieCentred(size * 0.45)
                .frame(width: size, height: size)
                .background(.white.opacity(0.22), in: Circle())
                .widgetAccentable()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Autre morceau au hasard vers \(bpm) BPM")
    }
}

/// "129 BPM", the number large: it's what you look for. Next to the die there's little room, so
/// the whole of it takes the largest size that fits: cutting either part ("1…" or "BPM" as "…")
/// loses what it says.
private struct BPMText: View {
    let bpm: Double
    var size: CGFloat = 30

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(size)
            line(size * 0.85)
            line(size * 0.72)
            line(size * 0.6)
        }
        .accessibilityElement(children: .combine)
    }

    private func line(_ size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(bpm > 0 ? "\(Int(bpm.rounded()))" : "–")
                .font(.system(size: size, weight: .bold, design: .rounded))
                .contentTransition(.numericText(value: bpm))
            Text("BPM")
                .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                .opacity(0.75)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

/// Track title and artist; slides in from below when the track changes.
private struct TrackText: View {
    let nowPlaying: WidgetShared.NowPlaying
    var titleLines = 2
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(nowPlaying.title)
                .font(large ? .system(size: 19, weight: .semibold) : .system(.subheadline, weight: .semibold))
                .lineLimit(titleLines)
                // Large on one line, a title runs out of room fast: a little smaller first,
                // cut only after that.
                .minimumScaleFactor(large ? 0.7 : 1)
            Text(nowPlaying.artist)
                .font(large ? .system(size: 16) : .caption)
                .opacity(0.75)
                .lineLimit(1)
        }
        .id(nowPlaying.id)
        .transition(.push(from: .bottom))
        // Dims while a re-roll is on its way, until the new track arrives.
        .invalidatableContent()
    }
}

/// The blurred artwork behind the content, darkened so white text stays readable.
private struct ArtworkBackground: View {
    let artwork: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.26, green: 0.18, blue: 0.55),
                                    Color(red: 0.10, green: 0.07, blue: 0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 24)
                    .scaleEffect(1.3)
                LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

private struct Artwork: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.12))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// "− 130 +": the tempo the die picks around, 5 BPM per tap to get across quickly
/// (the pick already takes ±2 BPM around it).
private struct TempoStepper: View {
    let bpm: Int

    var body: some View {
        HStack(spacing: 0) {
            stepButton(-5, symbol: "minus", label: "Tempo plus lent")
            VStack(spacing: -2) {
                Text("\(bpm)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(bpm)))
                Text("cible")
                    .font(.system(size: 8, weight: .semibold))
                    .textCase(.uppercase)
                    .opacity(0.6)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tempo cible \(bpm) BPM")
            stepButton(5, symbol: "plus", label: "Tempo plus rapide")
        }
        .frame(minHeight: 30)
        .background(.white.opacity(0.22), in: Capsule())
    }

    private func stepButton(_ step: Int, symbol: String, label: String) -> some View {
        Button(intent: AdjustTargetBPMIntent(step: step)) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                // Fills whatever the stepper is given, so it can line up with other buttons.
                .frame(minWidth: 24, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!WidgetShared.bpmRange.contains(bpm + step))
        .accessibilityLabel(label)
    }
}

/// Before anything has played: a big die and the tempo to pick around.
private struct StartView: View {
    let bpm: Int
    var horizontal = false

    var body: some View {
        let layout = horizontal
            ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        layout {
            Button(intent: PlayRandomIntent(bpm: bpm)) {
                HStack(spacing: 10) {
                    Image(systemName: "dice.fill")
                        .font(.system(size: horizontal ? 36 : 28, weight: .semibold))
                        .widgetAccentable()
                    Text("Au hasard").font(.system(.headline, design: .rounded))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            TempoStepper(bpm: bpm)
                .frame(width: horizontal ? 86 : nil, height: horizontal ? 38 : 30)
        }
    }
}

// MARK: – Families

private struct SmallView: View {
    let entry: RandomEntry
    private static let control: CGFloat = 34

    var body: some View {
        Group {
            if let now = entry.nowPlaying {
                VStack(alignment: .leading, spacing: 0) {
                    // The die sits by the stepper, both controls on one row, so the BPM and
                    // the track get the whole width and can be large.
                    BPMText(bpm: now.bpm, size: 34)
                    Spacer(minLength: 4)
                    TrackText(nowPlaying: now, titleLines: 1, large: true)
                    Spacer(minLength: 6)
                    HStack(spacing: 8) {
                        TempoStepper(bpm: entry.targetBPM)
                        RerollButton(bpm: entry.targetBPM, size: Self.control)
                    }
                    .frame(height: Self.control)
                }
            } else {
                StartView(bpm: entry.targetBPM)
            }
        }
        // A little more than the system margin on the sides, so the artwork doesn't
        // brush the rounded edge.
        .padding(.horizontal, 6)
        .foregroundStyle(.white)
        .widgetURL(WidgetShared.nowPlayingURL)
        .containerBackground(for: .widget) { ArtworkBackground(artwork: entry.artwork) }
    }
}

private struct MediumView: View {
    let entry: RandomEntry
    private static let button: CGFloat = 38
    private static let gap: CGFloat = 10

    var body: some View {
        Group {
            if let now = entry.nowPlaying {
                HStack(spacing: 14) {
                    Artwork(image: entry.artwork, size: 112)
                    VStack(alignment: .leading, spacing: 0) {
                        BPMText(bpm: now.bpm, size: 28)
                        Spacer(minLength: 2)
                        TrackText(nowPlaying: now, titleLines: 2)
                        Spacer(minLength: 6)
                        // Four even slots: play, die, then the stepper as wide as two buttons.
                        HStack(spacing: Self.gap) {
                            Button(intent: TogglePlaybackIntent()) {
                                Image(systemName: now.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .frame(width: Self.button, height: Self.button)
                                    .background(.white.opacity(0.22), in: Circle())
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(now.isPlaying ? "Pause" : "Lecture")
                            RerollButton(bpm: entry.targetBPM, size: Self.button)
                            TempoStepper(bpm: entry.targetBPM)
                                .frame(width: Self.button * 2 + Self.gap, height: Self.button)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                StartView(bpm: entry.targetBPM, horizontal: true)
            }
        }
        // A little more than the system margin on the sides, so the artwork doesn't
        // brush the rounded edge.
        .padding(.horizontal, 6)
        .foregroundStyle(.white)
        .widgetURL(WidgetShared.nowPlayingURL)
        .containerBackground(for: .widget) { ArtworkBackground(artwork: entry.artwork) }
    }
}

/// Lock Screen, round: a die and the tempo; a tap plays something new.
private struct CircularView: View {
    let entry: RandomEntry

    var body: some View {
        Button(intent: PlayRandomIntent(bpm: entry.targetBPM)) {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "dice.fill").font(.system(size: 18, weight: .semibold))
                        .dieCentred(18)
                    Text("\(entry.targetBPM)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Morceau au hasard vers \(entry.targetBPM) BPM")
        // When the Lock Screen opens the app instead of running the button, the app plays.
        .widgetURL(WidgetShared.randomURL(bpm: entry.targetBPM))
        .containerBackground(for: .widget) {}
    }
}

/// Lock Screen, wide: what's playing and its BPM; a tap re-rolls.
private struct RectangularView: View {
    let entry: RandomEntry

    var body: some View {
        Button(intent: PlayRandomIntent(bpm: entry.targetBPM)) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    if let now = entry.nowPlaying {
                        Text(now.bpm > 0 ? "\(Int(now.bpm.rounded())) BPM" : "Au hasard")
                            .font(.system(.headline, design: .rounded))
                            .monospacedDigit()
                            .widgetAccentable()
                        Text(now.title).font(.caption).lineLimit(1)
                        Text(now.artist).font(.caption).opacity(0.7).lineLimit(1)
                    } else {
                        Text("Au hasard").font(.system(.headline, design: .rounded)).widgetAccentable()
                        Text("vers \(entry.targetBPM) BPM").font(.caption)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "dice.fill").font(.title3)
            }
        }
        .buttonStyle(.plain)
        .widgetURL(WidgetShared.randomURL(bpm: entry.targetBPM))
        .containerBackground(for: .widget) {}
    }
}
