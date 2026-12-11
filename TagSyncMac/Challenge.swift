import Foundation
import Observation

/// « Défi »: tag the library a few tracks a day, towards a date you choose (Réglages › Défi).
/// The tags go to Rekordbox as usual; only the goal and the history of the days live here,
/// in ~/Library/Application Support/TagSync/challenge.json.
@MainActor
@Observable
final class Challenge {
    static let shared = Challenge()

    /// The session under way and the last one's summary, while the app runs (switching tabs
    /// mustn't lose them).
    var session: ChallengeSession?
    var summary: ChallengeSession?

    /// A track counts as tagged with an energy and at least two of Style, Éléments and Situation.
    /// Less than that (a rating only, an energy only, one category): probably stopped half-way,
    /// so it comes back in the challenge.
    static func isTagged(_ t: Track) -> Bool { !t.energy.isEmpty && filledDetails(t) >= 2 }

    /// How many of Style, Éléments and Situation have at least one tag.
    static func filledDetails(_ t: Track) -> Int {
        [t.style, t.components, t.situation].filter { !$0.isEmpty }.count
    }

    enum Order: String, CaseIterable, Identifiable, Codable {
        case onKeyFirst, recent, random
        var id: String { rawValue }
        var title: String {
            switch self {
            case .onKeyFirst: "Sur ma clé d'abord"
            case .recent: "Ajouts récents"
            case .random: "Au hasard"
            }
        }
    }

    struct Day: Codable {
        /// Tracks tagged in a session that day.
        var tagged: [String] = []
        /// The day's goal, fixed at the first session (so the streak keeps its meaning).
        var quota: Int?
        var seconds: Int = 0
        /// Passed today: not offered again until tomorrow.
        var skipped: [String] = []
    }

    private struct Saved: Codable {
        var goalDate: Date
        var weekdays: [Int]
        var days: [String: Day]
        var genres: [String] = []
        var bpmMin: Double?
        var bpmMax: Double?
        var order: Order = .onKeyFirst
    }

    // MARK: Settings

    /// Everything tagged by then.
    var goalDate: Date { didSet { save() } }
    /// Challenge days (Calendar weekday: 1 = Sunday … 7 = Saturday).
    var weekdays: Set<Int> { didSet { save() } }

    // MARK: Today's pick

    var genres: Set<String> = [] { didSet { save() } }
    var bpmMin: Double? { didSet { save() } }
    var bpmMax: Double? { didSet { save() } }
    var order: Order = .onKeyFirst { didSet { save() } }

    private(set) var days: [String: Day] = [:]

    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/TagSync/challenge.json")
    private var loading = true

    private init() {
        let cal = Calendar.current
        if let data = try? Data(contentsOf: Self.file),
           let s = try? JSONDecoder().decode(Saved.self, from: data) {
            goalDate = s.goalDate
            weekdays = Set(s.weekdays)
            days = s.days
            genres = Set(s.genres)
            bpmMin = s.bpmMin
            bpmMax = s.bpmMax
            order = s.order
        } else {
            goalDate = cal.date(byAdding: .month, value: 6, to: cal.startOfDay(for: .now)) ?? .now
            weekdays = [2, 3, 4, 5, 6]
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = Saved(goalDate: goalDate, weekdays: weekdays.sorted(), days: days, genres: genres.sorted(),
                      bpmMin: bpmMin, bpmMax: bpmMax, order: order)
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }

    // MARK: Days

    static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    var today: Day { days[Self.key(.now)] ?? Day() }
    var doneToday: Int { today.tagged.count }

    func isChallengeDay(_ date: Date) -> Bool { weekdays.contains(Calendar.current.component(.weekday, from: date)) }

    /// Challenge days from `from` (included) to the goal date (included).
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

    /// Tracks a day to reach the goal, for `untagged` tracks left (today's work counted back in,
    /// so the number doesn't shrink while you tag).
    func perDay(untagged: Int, goal: Date? = nil) -> Int {
        let start = Date.now
        let left = untagged + doneToday
        let n = challengeDays(from: start, to: goal ?? goalDate)
        guard left > 0 else { return 0 }
        return n > 0 ? Int((Double(left) / Double(n)).rounded(.up)) : left
    }

    /// Today's goal: fixed once a session started today; 0 on a rest day.
    func quotaToday(untagged: Int) -> Int {
        if let q = today.quota { return q }
        return isChallengeDay(.now) ? perDay(untagged: untagged) : 0
    }

    /// Days in a row the goal was met (rest days don't break it; today counts once met).
    var streak: Int {
        let cal = Calendar.current
        var d = cal.startOfDay(for: .now), n = 0
        for i in 0..<3650 {
            let day = days[Self.key(d)]
            let met = day.map { $0.tagged.count >= max($0.quota ?? 1, 1) } ?? false
            if met { n += 1 }
            else if i == 0 || !isChallengeDay(d) { /* today not over yet, or a rest day */ }
            else { break }
            guard let prev = cal.date(byAdding: .day, value: -1, to: d) else { break }
            d = prev
            if days.keys.min().map({ Self.key(d) < $0 }) ?? true { break }
        }
        return n
    }

    /// Tracks tagged in sessions over the last `count` days, oldest first.
    func lastDays(_ count: Int) -> [(date: Date, done: Int, quota: Int?)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return (0..<count).reversed().compactMap { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
            let day = days[Self.key(d)]
            return (d, day?.tagged.count ?? 0, day?.quota)
        }
    }

    // MARK: Picking tracks

    /// Untagged tracks matching today's pick, in the chosen order (passed ones left out).
    func candidates(in library: Library) -> [Track] {
        let skipped = Set(today.skipped)
        let list = library.tracks.filter { t in
            guard t.playable, !Self.isTagged(t), !skipped.contains(t.id) else { return false }
            if !genres.isEmpty, !genres.contains(t.genre) { return false }
            if let bpmMin, t.bpm < bpmMin { return false }
            if let bpmMax, t.bpm > bpmMax { return false }
            return true
        }
        let sorted: [Track]
        switch order {
        case .recent:
            sorted = list.sorted { $0.addedAt > $1.addedAt }
        case .random:
            // Same order all day, so quitting and coming back offers the same tracks.
            let seed = Self.key(.now)
            sorted = list.sorted { Self.hash($0.id + seed) < Self.hash($1.id + seed) }
        case .onKeyFirst:
            let onKey = Set(USBKeys.shared.keys.flatMap(\.keyTracks.keys))
            sorted = list.sorted { a, b in
                let ka = onKey.contains(a.id), kb = onKey.contains(b.id)
                return ka != kb ? ka : a.addedAt > b.addedAt
            }
        }
        // Tracks started and left half-way come first (in the chosen order), then the untouched ones.
        return sorted.filter(Self.isStarted) + sorted.filter { !Self.isStarted($0) }
    }

    /// Something was tagged or rated, but not enough to count as tagged.
    static func isStarted(_ t: Track) -> Bool { t.rating > 0 || !t.allTags.isEmpty }

    private static func hash(_ s: String) -> UInt64 {
        s.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 }   // FNV-1a: stable between launches
    }

    // MARK: Recording

    func startSession(quota: Int) {
        let k = Self.key(.now)
        var d = days[k] ?? Day()
        if d.quota == nil { d.quota = quota }
        days[k] = d
        save()
    }

    func recordTagged(_ id: String) {
        let k = Self.key(.now)
        var d = days[k] ?? Day()
        guard !d.tagged.contains(id) else { return }
        d.tagged.append(id)
        days[k] = d
        save()
    }

    func recordSkipped(_ id: String) {
        let k = Self.key(.now)
        var d = days[k] ?? Day()
        if !d.skipped.contains(id) { d.skipped.append(id) }
        days[k] = d
        save()
    }

    func addTime(_ seconds: Int) {
        guard seconds > 0 else { return }
        let k = Self.key(.now)
        days[k, default: Day()].seconds += seconds
        save()
    }
}
