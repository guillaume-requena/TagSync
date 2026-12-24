import Foundation
import SwiftUI
import WidgetKit

/// « Défi » on the iPhone: the goal, the challenge days and the history of the days. Compiled
/// into the app and the widget: the app writes it to the App Group, the widget reads it there and
/// works out today's numbers itself, so it stays right after midnight without the app.
///
/// Same rules as the Mac's `Challenge`, but its own copy: the phone tags through TagStore and the
/// Mac through Rekordbox, each counts the tracks tagged on it.
struct ChallengeData: Codable, Equatable {
    struct Day: Codable, Equatable {
        /// Tracks tagged on the phone that day, in the Défi or not.
        var tagged: [String] = []
        /// The day's goal, fixed at the first session (so the streak keeps its meaning).
        var quota: Int?
        var seconds: Int = 0
        /// Passed today: not offered again until tomorrow.
        var skipped: [String] = []
    }

    enum Order: String, Codable, CaseIterable, Identifiable {
        case recent, random
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: return "Ajouts récents"
            case .random: return "Au hasard"
            }
        }
    }

    /// Everything tagged by then.
    var goalDate: Date
    /// Challenge days (Calendar weekday: 1 = Sunday … 7 = Saturday).
    var weekdays: [Int]
    var days: [String: Day] = [:]
    /// Today's pick: these genres only (none = all).
    var genres: [String] = []
    var order: Order = .recent
    /// Tracks left to tag when the app last counted. The widget can't see the library, and it
    /// needs this to work out a new day's goal.
    var untagged: Int = 0

    static func fresh() -> ChallengeData {
        let cal = Calendar.current
        return ChallengeData(goalDate: cal.date(byAdding: .month, value: 6, to: cal.startOfDay(for: .now)) ?? .now,
                             weekdays: [2, 3, 4, 5, 6])
    }

    init(goalDate: Date, weekdays: [Int]) {
        self.goalDate = goalDate
        self.weekdays = weekdays
    }

    // Missing fields get their default: a later version can add some without losing the history.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ChallengeData.fresh()
        goalDate = (try? c.decodeIfPresent(Date.self, forKey: .goalDate)) ?? fallback.goalDate
        weekdays = (try? c.decodeIfPresent([Int].self, forKey: .weekdays)) ?? fallback.weekdays
        days = (try? c.decodeIfPresent([String: Day].self, forKey: .days)) ?? [:]
        genres = (try? c.decodeIfPresent([String].self, forKey: .genres)) ?? []
        order = (try? c.decodeIfPresent(Order.self, forKey: .order)) ?? .recent
        untagged = (try? c.decodeIfPresent(Int.self, forKey: .untagged)) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case goalDate, weekdays, days, genres, order, untagged
    }

    // MARK: Days

    static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func day(at date: Date = .now) -> Day { days[Self.key(date)] ?? Day() }
    func done(at date: Date = .now) -> Int { day(at: date).tagged.count }

    func isChallengeDay(_ date: Date) -> Bool {
        weekdays.contains(Calendar.current.component(.weekday, from: date))
    }

    /// Challenge days from `from` (included) to `end` (included).
    func challengeDays(from: Date, to end: Date) -> Int {
        let cal = Calendar.current
        var d = cal.startOfDay(for: from), n = 0
        let last = cal.startOfDay(for: end)
        while d <= last, n < 5000 {
            if isChallengeDay(d) { n += 1 }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? last.addingTimeInterval(86400)
        }
        return n
    }

    /// Tracks a day to reach the goal (today's work counted back in, so the number doesn't
    /// shrink while you tag).
    func perDay(untagged: Int? = nil, at date: Date = .now) -> Int {
        let left = (untagged ?? self.untagged) + done(at: date)
        guard left > 0 else { return 0 }
        let n = challengeDays(from: date, to: goalDate)
        return n > 0 ? Int((Double(left) / Double(n)).rounded(.up)) : left
    }

    /// The day's goal: fixed once a session started that day; 0 on a rest day.
    func quota(untagged: Int? = nil, at date: Date = .now) -> Int {
        if let q = day(at: date).quota { return q }
        return isChallengeDay(date) ? perDay(untagged: untagged, at: date) : 0
    }

    /// Days in a row the goal was met (rest days don't break it; today counts once met).
    func streak(at date: Date = .now) -> Int {
        let cal = Calendar.current
        let first = days.keys.min()
        var d = cal.startOfDay(for: date), n = 0
        for i in 0..<3650 {
            let day = days[Self.key(d)]
            let met = day.map { $0.tagged.count >= max($0.quota ?? 1, 1) } ?? false
            if met { n += 1 }
            else if i == 0 || !isChallengeDay(d) { /* today not over yet, or a rest day */ }
            else { break }
            guard let prev = cal.date(byAdding: .day, value: -1, to: d) else { break }
            d = prev
            if first.map({ Self.key(d) < $0 }) ?? true { break }
        }
        return n
    }

    struct DayCount: Identifiable {
        let date: Date
        let done: Int
        let quota: Int?
        var id: Date { date }
        var met: Bool { quota.map { done >= max($0, 1) } ?? false }
    }

    /// Tracks tagged in sessions over the last `count` days, oldest first.
    func lastDays(_ count: Int, at date: Date = .now) -> [DayCount] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: date)
        return (0..<count).reversed().compactMap { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
            let day = days[Self.key(d)]
            return DayCount(date: d, done: day?.tagged.count ?? 0, quota: day?.quota)
        }
    }
}

/// Where the Défi lives and how the widget finds it.
enum ChallengeShared {
    static let kind = "Challenge"
    /// Opening this (a tap on the Défi widget) shows the Défi tab.
    static let url = URL(string: "tagsync://defi")!

    /// In the App Group so the widget can read it. Without the App Group (signed without the
    /// capability) the app keeps it in its Documents and the widget shows its placeholder.
    private static var groupFile: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetShared.appGroup)?
            .appendingPathComponent("challenge.json")
    }

    private static var documentsFile: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("challenge.json")
    }

    static func load() -> ChallengeData? {
        for url in [groupFile, documentsFile].compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url),
               let value = try? JSONDecoder().decode(ChallengeData.self, from: data) {
                return value
            }
        }
        return nil
    }

    static func save(_ value: ChallengeData) {
        guard let url = groupFile ?? documentsFile,
              let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Today: tracks done out of the day's goal. Used by the Défi tab and its widget.
struct ChallengeRing: View {
    let done: Int
    let quota: Int
    var lineWidth: CGFloat = 10
    var tint: Color = .accentColor

    var fraction: Double { quota > 0 ? min(Double(done) / Double(quota), 1) : (done > 0 ? 1 : 0) }

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: lineWidth)
            Circle().trim(from: 0, to: fraction)
                .stroke(fraction >= 1 ? Color.green : tint,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Défi du jour")
        .accessibilityValue(quota > 0 ? "\(done) sur \(quota)" : "\(done), jour de repos")
    }
}

extension ChallengeData {
    /// « 3 jours d'affilée », « pas de série ».
    static func streakText(_ streak: Int) -> String {
        streak == 0 ? "pas de série" : "\(streak) jour\(streak > 1 ? "s" : "") d'affilée"
    }

    /// The line under the goal: what's left today.
    static func todayText(done: Int, quota: Int) -> String {
        if quota == 0 { return "Jour de repos" }
        if done >= quota { return "Objectif atteint" }
        let left = quota - done
        return "Encore \(left) morceau\(left > 1 ? "x" : "")"
    }
}
