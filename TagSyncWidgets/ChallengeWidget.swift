import SwiftUI
import WidgetKit

// MARK: – Timeline

struct ChallengeEntry: TimelineEntry {
    let date: Date
    /// nil until the app has saved a Défi (or without the App Group).
    let data: ChallengeData?

    var done: Int { data?.done(at: date) ?? 0 }
    var quota: Int { data?.quota(at: date) ?? 0 }
    var streak: Int { data?.streak(at: date) ?? 0 }
}

struct ChallengeProvider: TimelineProvider {
    func placeholder(in context: Context) -> ChallengeEntry {
        var sample = ChallengeData.fresh()
        let key = ChallengeData.key(.now)
        sample.days[key] = .init(tagged: ["a", "b", "c"], quota: 5)
        return ChallengeEntry(date: .now, data: sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (ChallengeEntry) -> Void) {
        let data = ChallengeShared.load()
        completion(context.isPreview && data == nil ? placeholder(in: context) : ChallengeEntry(date: .now, data: data))
    }

    /// Now, then midnight: a new day starts at 0 with its own goal, worked out here from the
    /// saved history, without the app. The app asks for a redraw whenever the Défi changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ChallengeEntry>) -> Void) {
        let data = ChallengeShared.load()
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)) ?? .now.addingTimeInterval(86400)
        completion(Timeline(entries: [ChallengeEntry(date: .now, data: data),
                                      ChallengeEntry(date: midnight, data: data)],
                            policy: .atEnd))
    }
}

// MARK: – Widget

struct ChallengeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ChallengeShared.kind, provider: ChallengeProvider()) { entry in
            ChallengeWidgetView(entry: entry)
        }
        .configurationDisplayName("Défi")
        .description("Les morceaux tagués aujourd'hui, ton objectif et ta série.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct ChallengeWidgetView: View {
    let entry: ChallengeEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:    ChallengeCircular(entry: entry)
            case .accessoryRectangular: ChallengeRectangular(entry: entry)
            case .systemMedium:         ChallengeMedium(entry: entry)
            default:                    ChallengeSmall(entry: entry)
            }
        }
        .widgetURL(ChallengeShared.url)
    }
}

// MARK: – Pieces

/// The ring with today's count in the middle.
private struct RingCount: View {
    let entry: ChallengeEntry
    var lineWidth: CGFloat = 9

    var body: some View {
        ZStack {
            ChallengeRing(done: entry.done, quota: entry.quota, lineWidth: lineWidth, tint: .orange)
            VStack(spacing: -2) {
                Text("\(entry.done)")
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text(entry.quota > 0 ? "sur \(entry.quota)" : "repos")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
        }
    }
}

private struct StreakLine: View {
    let streak: Int
    var body: some View {
        Label(streak == 0 ? "pas de série" : "\(streak) j d'affilée", systemImage: "flame.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(streak > 0 ? Color.orange : Color.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .widgetAccentable()
    }
}

private struct ChallengeSmall: View {
    let entry: ChallengeEntry
    var body: some View {
        VStack(spacing: 8) {
            if entry.data == nil {
                EmptyChallenge()
            } else {
                RingCount(entry: entry)
                    .padding(.horizontal, 6)
                StreakLine(streak: entry.streak)
            }
        }
        .containerBackground(.background, for: .widget)
    }
}

private struct ChallengeMedium: View {
    let entry: ChallengeEntry
    var body: some View {
        HStack(spacing: 16) {
            if entry.data == nil {
                EmptyChallenge()
            } else {
                RingCount(entry: entry, lineWidth: 10)
                    .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Défi du jour").font(.headline)
                    Text(ChallengeData.todayText(done: entry.done, quota: entry.quota))
                        .font(.subheadline)
                        .foregroundStyle(entry.quota > 0 && entry.done >= entry.quota ? Color.green : Color.secondary)
                    StreakLine(streak: entry.streak)
                    Spacer(minLength: 0)
                    WeekDots(days: entry.data?.lastDays(7, at: entry.date) ?? [])
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .containerBackground(.background, for: .widget)
    }
}

/// The last seven days: filled when the goal was met, faint when something was tagged.
private struct WeekDots: View {
    let days: [ChallengeData.DayCount]
    private let fr = Locale(identifier: "fr_FR")

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days) { d in
                VStack(spacing: 3) {
                    Circle()
                        .fill(d.met ? Color.green : d.done > 0 ? Color.orange.opacity(0.5) : Color.secondary.opacity(0.2))
                        .frame(width: 12, height: 12)
                        .widgetAccentable()
                    Text(d.date.formatted(.dateTime.weekday(.narrow).locale(fr)))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("7 derniers jours : objectif tenu \(days.filter(\.met).count) fois")
    }
}

private struct EmptyChallenge: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "flame").font(.title2).foregroundStyle(.orange)
            Text("Ouvre le Défi dans TagSync")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Lock Screen circle: the streak with its flame in the middle, and around it a ring that fills
/// as today's tracks get tagged, so the empty part of the outline is what is left to tag today.
/// The system's capacity gauge only showed a bare number, unreadable at a glance, hence a
/// hand-drawn ring. Opacity, not colour, tells the parts apart: the Lock Screen draws in one tint.
private struct ChallengeCircular: View {
    let entry: ChallengeEntry

    private var isRestDay: Bool { entry.data != nil && entry.quota == 0 }
    private var isMet: Bool { entry.quota > 0 && entry.done >= entry.quota }
    private var left: Int { max(entry.quota - entry.done, 0) }

    /// A rest day has nothing left to tag: a full ring, but dimmed so it doesn't read as a win.
    private var fraction: Double {
        if isRestDay { return 1 }
        guard entry.quota > 0 else { return 0 }
        return min(Double(entry.done) / Double(entry.quota), 1)
    }

    private var ringOpacity: Double { isRestDay ? 0.45 : 1 }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .stroke(Color.white.opacity(0.25), lineWidth: 5)
                .padding(4)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Color.white.opacity(ringOpacity),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(4)
                .widgetAccentable()
            // Side by side, as on the Défi button in the app; small enough that two digits fit
            // inside the ring, and three still shrink to fit.
            HStack(alignment: .center, spacing: 2) {
                // Filled once today's goal is met, as on the Défi button in the app.
                Image(systemName: isMet ? "flame.fill" : "flame")
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                Text("\(entry.streak)")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Défi, série de \(entry.streak) jour\(entry.streak > 1 ? "s" : "")")
        .accessibilityValue(accessibilityValue)
        .containerBackground(for: .widget) {}
    }

    private var accessibilityValue: String {
        if entry.data == nil { return "Ouvre le Défi dans TagSync" }
        if isRestDay { return "Jour de repos" }
        if isMet { return "Objectif du jour atteint, \(entry.done) morceaux tagués" }
        return "\(entry.done) sur \(entry.quota) aujourd'hui, encore \(left) à taguer"
    }
}

private struct ChallengeRectangular: View {
    let entry: ChallengeEntry
    var body: some View {
        HStack(spacing: 8) {
            Gauge(value: ChallengeRing(done: entry.done, quota: entry.quota).fraction) {
                EmptyView()
            } currentValueLabel: {
                Text("\(entry.done)").monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            VStack(alignment: .leading, spacing: 1) {
                Text("Défi").font(.headline).widgetAccentable()
                Text(entry.quota > 0 ? "\(entry.done) / \(entry.quota) aujourd'hui" : "Jour de repos")
                    .font(.caption)
                    .monospacedDigit()
                Label("\(entry.streak) j", systemImage: "flame.fill")
                    .font(.caption)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) {}
    }
}
