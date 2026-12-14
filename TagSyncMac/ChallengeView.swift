import SwiftUI

/// « Défi » in the sidebar: today's goal and what to tag, then a session one track at a time,
/// then how far the library has come.
struct ChallengeView: View {
    var library = Library.shared
    var challenge = Challenge.shared
    // Kept by Challenge, not here: leaving the tab mid-session and coming back resumes it.
    private var session: ChallengeSession? {
        get { challenge.session }
        nonmutating set { challenge.session = newValue }
    }
    private var summary: ChallengeSession? {
        get { challenge.summary }
        nonmutating set { challenge.summary = newValue }
    }

    var body: some View {
        Group {
            if let session {
                ChallengeSessionView(session: Binding(get: { challenge.session ?? session },
                                                      set: { challenge.session = $0 })) { finish($0) }
                    .id(session.id)
            } else if let summary {
                ChallengeSummaryView(session: summary,
                                     onMore: { start(count: 10) },
                                     onDone: { self.summary = nil })
            } else {
                ChallengeHomeView { start(count: $0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start(count: Int) {
        let ids = challenge.candidates(in: library).prefix(count).map(\.id)
        guard !ids.isEmpty else { summary = nil; return }
        let untagged = library.tracks.filter { !Challenge.isTagged($0) }.count
        challenge.startSession(quota: challenge.quotaToday(untagged: untagged))
        summary = nil
        // Its first track plays before the session shows: no « Reprendre » cover flashing over
        // the music that was playing.
        var s = ChallengeSession(ids: ids, doneTodayAtStart: challenge.doneToday)
        if let t = library.byId[ids[0]], t.playable { Player.shared.play(t, in: [t]) }
        s.started1st = true
        session = s
    }

    private func finish(_ s: ChallengeSession) {
        challenge.addTime(Int(Date.now.timeIntervalSince(s.started)))
        // The session's music stops with it; other music started meanwhile goes on.
        if let id = Player.shared.current?.id, s.ids.contains(id) { Player.shared.pause() }
        session = nil
        summary = s.done.isEmpty ? nil : s
    }
}

/// One run through a batch of tracks.
struct ChallengeSession: Identifiable {
    let id = UUID()
    let ids: [String]
    var index = 0
    var done: [String] = []
    var skipped = 0
    /// Its first track was started (« Commencer »): coming back later doesn't take over the music.
    var started1st = false
    let started = Date.now
    /// The day's count when the session started (to tell when the goal is reached).
    var doneTodayAtStart: Int
}

// MARK: – Home

private struct ChallengeHomeView: View {
    var library = Library.shared
    @Bindable var challenge = Challenge.shared
    var onStart: (Int) -> Void

    var body: some View {
        let untagged = library.tracks.filter { !Challenge.isTagged($0) }
        let quota = challenge.quotaToday(untagged: untagged.count)
        let done = challenge.doneToday
        let candidates = challenge.candidates(in: library)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(done: done, quota: quota)

                ChallengeCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Aujourd'hui je tague").font(.headline)
                        genrePicker(untagged)
                        bpmPicker
                        HStack(spacing: 10) {
                            Text("Ordre").foregroundStyle(.secondary)
                            Picker("Ordre", selection: $challenge.order) {
                                ForEach(Challenge.Order.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        }
                        Divider()
                        HStack {
                            Text(candidates.isEmpty ? "Aucun morceau à taguer avec ces filtres."
                                 : "\(candidates.count) morceau\(candidates.count > 1 ? "x" : "") à taguer")
                                .foregroundStyle(.secondary)
                            Spacer()
                            let left = max(quota - done, 0)
                            Button {
                                onStart(left > 0 ? left : 10)
                            } label: {
                                Label(left > 0 ? "Commencer · \(min(left, candidates.count))"
                                               : "Session bonus · 10",
                                      systemImage: "play.fill")
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                            .disabled(candidates.isEmpty)
                        }
                    }
                }

                ChallengeProgress(highlight: [])
            }
            .padding(28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(done: Int, quota: Int) -> some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Défi du jour").font(.largeTitle.weight(.bold))
                HStack(spacing: 10) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)
                        .locale(Locale(identifier: "fr_FR"))).capitalized)
                    StreakBadge(streak: challenge.streak)
                }
                .foregroundStyle(.secondary)
                Text(quota == 0 ? "Jour de repos. Une session bonus reste possible."
                     : done >= quota ? "Objectif du jour atteint. Le reste, c'est du bonus."
                     : "Encore \(quota - done) morceau\(quota - done > 1 ? "x" : "") pour tenir ton objectif.")
                    .font(.callout)
                    .foregroundStyle(done >= quota && quota > 0 ? .green : .secondary)
            }
            Spacer()
            DayRing(done: done, quota: quota)
                .frame(width: 104, height: 104)
        }
    }

    private func genrePicker(_ untagged: [Track]) -> some View {
        // Genres with the most tracks left to tag first.
        let counts = Dictionary(grouping: untagged.filter { !$0.genre.isEmpty }, by: \.genre).mapValues(\.count)
        let sorted = counts.keys.sorted { counts[$0]! > counts[$1]! }
        let shown = Array(sorted.prefix(10))
        let more = sorted.dropFirst(10)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Genre").foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                BigChip(text: "Tous", selected: challenge.genres.isEmpty, size: .medium) { challenge.genres = [] }
                ForEach(shown + challenge.genres.filter { !shown.contains($0) }.sorted(), id: \.self) { g in
                    BigChip(text: g, detail: counts[g].map(String.init), selected: challenge.genres.contains(g),
                            size: .medium) {
                        if challenge.genres.contains(g) { challenge.genres.remove(g) } else { challenge.genres.insert(g) }
                    }
                }
                if !more.isEmpty {
                    Menu {
                        ForEach(Array(more), id: \.self) { g in
                            Button("\(g) · \(counts[g] ?? 0)") { challenge.genres.insert(g) }
                        }
                    } label: {
                        Text("Autres genres")
                    }
                    .menuStyle(.button)
                    .fixedSize()
                }
            }
        }
    }

    /// Whole BPMs while dragging.
    private func rounded(_ b: Binding<Double>) -> Binding<Double> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0.rounded() })
    }

    private var bpmPicker: some View {
        let on = Binding(get: { challenge.bpmMin != nil || challenge.bpmMax != nil },
                         set: { v in
                             if v { challenge.bpmMin = 120; challenge.bpmMax = 132 }
                             else { challenge.bpmMin = nil; challenge.bpmMax = nil }
                         })
        let lo = Binding(get: { challenge.bpmMin ?? 120 },
                         set: { challenge.bpmMin = $0; if let m = challenge.bpmMax, m < $0 { challenge.bpmMax = $0 } })
        let hi = Binding(get: { challenge.bpmMax ?? 132 },
                         set: { challenge.bpmMax = $0; if let m = challenge.bpmMin, m > $0 { challenge.bpmMin = $0 } })
        return HStack(spacing: 10) {
            Toggle("BPM", isOn: on).toggleStyle(.switch).controlSize(.small)
            if on.wrappedValue {
                Text("de").foregroundStyle(.secondary)
                // No `step`: with one, macOS draws a tick per BPM (a grey dashed line).
                Slider(value: rounded(lo), in: 80...180).frame(width: 140)
                BPMField(value: lo)
                Text("à").foregroundStyle(.secondary)
                Slider(value: rounded(hi), in: 80...180).frame(width: 140)
                BPMField(value: hi)
            } else {
                Text("Tous les BPM").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: – Session

private struct ChallengeSessionView: View {
    @Binding var session: ChallengeSession
    var onFinish: (ChallengeSession) -> Void
    var library = Library.shared
    var player = Player.shared
    var challenge = Challenge.shared
    @State private var missing: String?
    @State private var toDelete: [String]?
    @FocusState private var focused: Bool

    private var track: Track? {
        session.ids.indices.contains(session.index) ? library.byId[session.ids[session.index]] : nil
    }

    /// Other music than the session's, listened to half-way: the session waits under a cover.
    private var elsewhere: Track? {
        guard let other = player.current, !session.ids.contains(other.id) else { return nil }
        return other
    }

    private func resumeCover(_ other: Track) -> some View {
        VStack {
            Button { playCurrent(force: true) } label: {
                Label("Reprendre le défi", systemImage: "play.fill")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 18).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .help("↩")
        }
        .padding(28)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.15))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if let t = track {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            trackHeader(t)
                            tagSections(t)
                        }
                        .padding(24)
                        .frame(maxWidth: 900)
                        .frame(maxWidth: .infinity)
                    }
                    Divider()
                    bottomBar(t)
                }
                .blur(radius: elsewhere == nil ? 0 : 8)
                .allowsHitTesting(elsewhere == nil)
                // Gone at once on resume, not animated: the player bar leaving at the same time
                // would move it on its way out.
                .overlay { if let other = elsewhere { resumeCover(other) } }
            } else {
                Spacer()
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: key)
        // Back to a session while other music plays (listened to half-way): it keeps playing, in the
        // bar at the bottom, until ▶ here or the next track.
        // Just started (« Commencer »): its first track plays at once, whatever was playing.
        .onAppear {
            focused = true
            playCurrent(force: !session.started1st)
            session.started1st = true
        }
        .onChange(of: session.index) { _, _ in missing = nil; playCurrent(force: true) }
        .confirmDelete($toDelete)
        // Deleted from here: on to the next track.
        .onChange(of: track == nil) { _, gone in if gone, session.index < session.ids.count { next() } }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Text("\(min(session.index + 1, session.ids.count)) / \(session.ids.count)")
                .font(.headline.monospacedDigit())
            ProgressView(value: Double(session.index), total: Double(max(session.ids.count, 1)))
                .progressViewStyle(.linear)
            Text("\(session.done.count) tagué\(session.done.count > 1 ? "s" : "")")
                .foregroundStyle(.secondary).monospacedDigit()
            HStack(spacing: 2) {
                Button { back() } label: {
                    Image(systemName: "chevron.left").frame(width: 22)
                }
                .disabled(session.index == 0)
                .help("Morceau précédent (⇧← ou B)")
                Button { skip() } label: {
                    Image(systemName: "chevron.right").frame(width: 22)
                }
                .help("Passer au suivant (⇧→ ou S)")
            }
            Button { onFinish(session) } label: {
                Text("Quitter").padding(.horizontal, 4)
            }
            .help("Échap")
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }

    private func trackHeader(_ t: Track) -> some View {
        HStack(alignment: .top, spacing: 22) {
            ArtworkView(track: t, iconSize: 50, corner: 12)
                .frame(width: 190, height: 190)
            VStack(alignment: .leading, spacing: 6) {
                Text(t.title).font(.title.weight(.bold)).lineLimit(2)
                Text(t.artist).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                Text([t.genre, t.bpmText.isEmpty ? "" : "\(t.bpmText) BPM", t.key, t.durationText]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                OnKeyBadge(trackId: t.id)
                Spacer(minLength: 8)
                WaveformBar(track: player.current?.id == t.id ? t : nil,
                            progress: player.current?.id == t.id ? player.progress : 0) { f in
                    if player.current?.id == t.id { player.seek(to: f) } else { playCurrent(force: true) }
                }
                    .frame(height: 56)
                HStack(spacing: 12) {
                    Button { playPause() } label: {
                        Image(systemName: player.isPlaying && player.current?.id == t.id ? "pause.fill" : "play.fill")
                            .frame(width: 18)
                    }
                    Text("espace : lecture · ← → : 10 s · ⇧← ⇧→ : précédent, suivant").font(.caption).foregroundStyle(.tertiary)
                    Spacer()
                    RatingView(rating: t.rating) { library.setRating($0, for: t.id) }
                        .scaleEffect(1.3, anchor: .trailing)
                }
            }
        }
    }

    private func tagSections(_ t: Track) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            section(.energy, t, size: .large, numbered: true, required: true)
            // Two of these three are needed: they are flagged together while fewer are filled.
            let details = Challenge.filledDetails(t) < 2
            section(.style, t, size: .large, numbered: false, required: details)
            section(.components, t, size: .large, numbered: false, required: details)
            section(.situation, t, size: .large, numbered: false, required: details)
        }
    }

    private func section(_ cat: TagCategory, _ t: Track, size: BigChip.Size, numbered: Bool, required: Bool) -> some View {
        let names = library.myTags[cat] ?? []
        let missingHere = required && t.tags(cat).isEmpty && missing != nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(cat.title).font(.headline)
                if numbered { Text("touches 1 à \(min(names.count, 9))").font(.caption).foregroundStyle(.tertiary) }
                if cat != .energy { Text("2 sur 3 parmi Style, Éléments, Situation").font(.caption).foregroundStyle(.tertiary) }
            }
            .foregroundStyle(missingHere ? .orange : .primary)
            FlowLayout(spacing: 8) {
                ForEach(Array(names.enumerated()), id: \.element) { i, name in
                    BigChip(text: name, number: numbered && i < 9 ? i + 1 : nil,
                            selected: t.tags(cat).contains(name), size: size) {
                        library.toggleTag(name, cat, for: t.id)
                        Haptics.selection()
                        missing = nil
                    }
                }
            }
        }
    }

    private func bottomBar(_ t: Track) -> some View {
        HStack(spacing: 12) {
            if let missing {
                Label(missing, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            } else {
                Text("Une énergie et 2 catégories sur 3 (Style, Éléments, Situation), et le morceau compte.")
                    .font(.callout).foregroundStyle(.tertiary)
            }
            Spacer()
            Button(role: .destructive) { toDelete = [t.id] } label: {
                Image(systemName: "trash")
            }
            .controlSize(.large)
            .help("Supprimer ce morceau de ta bibliothèque")
            Button { validate() } label: {
                HStack(spacing: 6) { Text("Valider, suivant"); KeyHint("↩") }.padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }

    // MARK: Actions

    private func key(_ press: KeyPress) -> KeyPress.Result {
        // Arrow keys carry .function and .numericPad: not modifiers the user pressed.
        let mods = press.modifiers.subtracting([.numericPad, .function])
        // ⇧← ⇧→: previous / next track.
        if mods == .shift {
            switch press.key {
            case .leftArrow: back(); return .handled
            case .rightArrow: skip(); return .handled
            default: return .ignored
            }
        }
        guard mods.isEmpty else { return .ignored }
        // Under the « Reprendre » cover: return resumes (space stays with the music playing).
        if elsewhere != nil {
            switch press.key {
            case .return: playCurrent(force: true); return .handled
            case .space: player.togglePlay(); return .handled
            case .escape: onFinish(session); return .handled
            default: return .ignored
            }
        }
        switch press.key {
        case .space: playPause(); return .handled
        case .return: validate(); return .handled
        case .escape: onFinish(session); return .handled
        case .leftArrow: player.skip(-10); return .handled
        case .rightArrow: player.skip(10); return .handled
        default: break
        }
        let c = press.characters.lowercased()
        if c == "s" { skip(); return .handled }
        if c == "b" { back(); return .handled }
        // 1…9 = energy; on a French keyboard the top row gives & é " ' ( § è ! ç without ⇧.
        let azerty = ["&": 1, "é": 2, "\"": 3, "'": 4, "(": 5, "§": 6, "è": 7, "!": 8, "ç": 9]
        if let n = Int(c) ?? azerty[c], let t = track {
            let names = library.myTags[.energy] ?? []
            if n >= 1, n <= names.count {
                library.toggleTag(names[n - 1], .energy, for: t.id)
                Haptics.selection()
                missing = nil
                return .handled
            }
        }
        return .ignored
    }

    private func validate() {
        guard let t = track else { return next() }
        guard Challenge.isTagged(t) else {
            let details = Challenge.filledDetails(t) < 2
            missing = t.energy.isEmpty && details ? "Il manque une énergie, et 2 catégories sur 3 parmi Style, Éléments, Situation."
                    : t.energy.isEmpty ? "Il manque une énergie."
                    : "Remplis au moins 2 catégories sur 3 parmi Style, Éléments, Situation."
            return
        }
        challenge.recordTagged(t.id)
        if !session.done.contains(t.id) { session.done.append(t.id) }
        next()
    }

    /// On to the next track; one not tagged yet counts as skipped (not offered again today).
    private func skip() {
        if let t = track, !session.done.contains(t.id), !Challenge.isTagged(t) {
            challenge.recordSkipped(t.id)
            session.skipped += 1
        }
        next()
    }

    /// Back to the previous track, to fix or finish it.
    private func back() {
        guard session.index > 0 else { return }
        session.index -= 1
    }

    private func next() {
        if session.index + 1 >= session.ids.count { session.index = session.ids.count; onFinish(session) }
        else { session.index += 1 }
    }

    /// Plays the session's track; without `force`, not over other music playing.
    private func playCurrent(force: Bool) {
        guard let t = track, t.playable, player.current?.id != t.id else { return }
        if !force, player.isPlaying, let other = player.current, !session.ids.contains(other.id) { return }
        player.play(t, in: [t])
    }

    /// ▶ / space: this track (taking over from other music), or pause it.
    private func playPause() {
        if let t = track, player.current?.id != t.id { playCurrent(force: true) } else { player.togglePlay() }
    }
}

// MARK: – Summary

private struct ChallengeSummaryView: View {
    let session: ChallengeSession
    var onMore: () -> Void
    var onDone: () -> Void
    var library = Library.shared
    var challenge = Challenge.shared

    var body: some View {
        let untagged = library.tracks.filter { !Challenge.isTagged($0) }.count
        let quota = challenge.quotaToday(untagged: untagged)
        let done = challenge.doneToday
        let reachedNow = quota > 0 && done >= quota && session.doneTodayAtStart < quota
        let minutes = max(Int(Date.now.timeIntervalSince(session.started) / 60), 1)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(session.done.count) morceau\(session.done.count > 1 ? "x" : "") tagué\(session.done.count > 1 ? "s" : "")")
                            .font(.largeTitle.weight(.bold))
                        HStack(spacing: 10) {
                            StreakBadge(streak: challenge.streak)
                            Text("\(minutes) min")
                            if session.skipped > 0 { Text("\(session.skipped) passé\(session.skipped > 1 ? "s" : "")") }
                        }
                        .foregroundStyle(.secondary)
                        if reachedNow {
                            Label("Objectif du jour atteint", systemImage: "checkmark.seal.fill")
                                .font(.headline).foregroundStyle(.green)
                        }
                    }
                    Spacer()
                    DayRing(done: done, quota: quota).frame(width: 104, height: 104)
                }
                ChallengeProgress(highlight: Set(session.done.compactMap { library.byId[$0]?.genre }))
                HStack {
                    Spacer()
                    Button("Encore 10", action: onMore).controlSize(.large)
                    Button("Terminé", action: onDone)
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: – Progress

/// The whole library, the last days, and genre by genre.
private struct ChallengeProgress: View {
    /// Genres tagged in the session just done: shown first.
    let highlight: Set<String>
    var library = Library.shared
    var challenge = Challenge.shared

    var body: some View {
        let tracks = library.tracks
        let tagged = tracks.filter(Challenge.isTagged).count
        let byGenre = Dictionary(grouping: tracks, by: { $0.genre.isEmpty ? "Sans genre" : $0.genre })
            .map { (genre: $0.key, total: $0.value.count, tagged: $0.value.filter(Challenge.isTagged).count) }
            .sorted { a, b in
                let ha = highlight.contains(a.genre), hb = highlight.contains(b.genre)
                return ha != hb ? ha : a.total > b.total
            }
        ChallengeCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bibliothèque").font(.headline)
                        Spacer()
                        Text("\(tagged) / \(tracks.count) · \(percent(tagged, tracks.count))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(tagged), total: Double(max(tracks.count, 1)))
                    Text("Fin prévue le \(challenge.goalDate.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "fr_FR")))) · à régler dans Réglages › Défi")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                WeekBars(days: challenge.lastDays(14))
                VStack(alignment: .leading, spacing: 8) {
                    Text("Par genre").font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                        ForEach(byGenre.prefix(10), id: \.genre) { g in
                            GridRow {
                                Text(g.genre)
                                    .fontWeight(highlight.contains(g.genre) ? .semibold : .regular)
                                    .lineLimit(1)
                                    .frame(width: 150, alignment: .leading)
                                ProgressView(value: Double(g.tagged), total: Double(max(g.total, 1)))
                                    .tint(highlight.contains(g.genre) ? .green : nil)
                                Text("\(g.tagged) / \(g.total)").monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 80, alignment: .trailing)
                            }
                        }
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func percent(_ a: Int, _ b: Int) -> String {
        guard b > 0 else { return "0 %" }
        let p = Double(a) / Double(b) * 100
        return p < 10 ? String(format: "%.1f %%", p) : "\(Int(p)) %"
    }
}

/// The last two weeks, one bar a day (green when the day's goal was met).
private struct WeekBars: View {
    let days: [(date: Date, done: Int, quota: Int?)]
    var body: some View {
        let top = max(days.map { max($0.done, $0.quota ?? 0) }.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 6) {
            Text("14 derniers jours").font(.headline)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.date) { d in
                    let met = d.quota.map { d.done >= max($0, 1) } ?? false
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.1))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(met ? Color.green : Theme.accent)
                                .frame(height: CGFloat(d.done) / CGFloat(top) * 60)
                        }
                        .frame(height: 60)
                        Text(d.date.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "fr_FR"))))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .help("\(d.date.formatted(.dateTime.day().month().locale(Locale(identifier: "fr_FR")))) : \(d.done) tagué\(d.done > 1 ? "s" : "")")
                }
            }
        }
    }
}

// MARK: – Pieces

private struct ChallengeCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Today: tracks done out of the day's goal.
private struct DayRing: View {
    let done: Int
    let quota: Int
    var body: some View {
        let fraction = quota > 0 ? min(Double(done) / Double(quota), 1) : (done > 0 ? 1 : 0)
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 10)
            Circle().trim(from: 0, to: fraction)
                .stroke(fraction >= 1 ? Color.green : Theme.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: fraction)
            VStack(spacing: 0) {
                Text("\(done)").font(.title.weight(.bold)).monospacedDigit()
                Text(quota > 0 ? "sur \(quota)" : "bonus").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct StreakBadge: View {
    let streak: Int
    var body: some View {
        Label(streak == 0 ? "pas de série" : "\(streak) jour\(streak > 1 ? "s" : "") d'affilée",
              systemImage: "flame.fill")
            .foregroundStyle(streak > 0 ? .orange : .secondary)
            .help("Jours d'affilée où l'objectif a été tenu (les jours de repos ne cassent pas la série)")
    }
}

private struct KeyHint: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.caption.monospaced())
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
    }
}

/// A tag you can hit from across the room.
struct BigChip: View {
    enum Size { case medium, large }
    let text: String
    var number: Int? = nil
    var detail: String? = nil
    let selected: Bool
    var size: Size = .large
    var onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                if let number {
                    Text("\(number)").font(.caption.monospacedDigit().bold())
                        .foregroundStyle(selected ? .white.opacity(0.8) : .secondary)
                }
                Text(text)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(selected ? .white.opacity(0.8) : .secondary)
                }
            }
            .font(size == .large ? .title3.weight(.medium) : .body)
            .padding(.horizontal, size == .large ? 16 : 11)
            .padding(.vertical, size == .large ? 9 : 5)
            .background(selected ? Theme.accent : Color.primary.opacity(hovering ? 0.12 : 0.07),
                        in: RoundedRectangle(cornerRadius: size == .large ? 10 : 8))
            .foregroundStyle(selected ? .white : .primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: – Settings › Défi

struct ChallengeSetupView: View {
    @Bindable var challenge = Challenge.shared
    var library = Library.shared
    private let fr = Locale(identifier: "fr_FR")

    var body: some View {
        let untagged = library.tracks.filter { !Challenge.isTagged($0) }.count
        let months = Binding<Double>(
            get: {
                let m = Calendar.current.dateComponents([.month], from: Calendar.current.startOfDay(for: .now),
                                                        to: challenge.goalDate).month ?? 6
                return Double(min(max(m, 1), 24))
            },
            set: { v in
                let cal = Calendar.current
                challenge.goalDate = cal.date(byAdding: .month, value: Int(v), to: cal.startOfDay(for: .now)) ?? challenge.goalDate
            })
        let perDay = challenge.perDay(untagged: untagged)
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsSectionTitle("Objectif")
                Text("Un morceau compte comme tagué avec une énergie et au moins 2 catégories sur 3 parmi Style, Éléments et Situation. Sinon, il revient dans le défi : tu t'es sans doute arrêté en cours de route.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Text("Tout taguer d'ici")
                    Slider(value: months, in: 1...24, step: 1)
                    Text("\(Int(months.wrappedValue)) mois").monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(perDay)").font(.system(size: 34, weight: .bold)).monospacedDigit()
                    Text("morceaux par jour de défi").font(.title3)
                }
                Text("\(untagged) à taguer · fin le \(challenge.goalDate.formatted(.dateTime.day().month(.wide).year().locale(fr))) · environ \(max(perDay * 45 / 60, 1)) min par jour (45 s par morceau)")
                    .font(.callout).foregroundStyle(.secondary)
                if challenge.today.quota != nil {
                    Text("L'objectif d'aujourd'hui est déjà fixé : le nouveau rythme compte à partir de demain.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SettingsSectionTitle("Jours de défi")
                HStack(spacing: 6) {
                    // Monday first, as in France.
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                        let name = Calendar.current.shortWeekdaySymbols(locale: fr)[d - 1]
                        BigChip(text: name.capitalized, selected: challenge.weekdays.contains(d), size: .medium) {
                            if challenge.weekdays.contains(d) {
                                if challenge.weekdays.count > 1 { challenge.weekdays.remove(d) }
                            } else { challenge.weekdays.insert(d) }
                        }
                    }
                }
                Text("Les autres jours sont des jours de repos : ils ne cassent pas ta série.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SettingsSectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(.semibold)
            VStack { Divider() }
        }
    }
}

private extension Calendar {
    func shortWeekdaySymbols(locale: Locale) -> [String] {
        var c = self
        c.locale = locale
        return c.shortWeekdaySymbols
    }
}

/// A BPM typed by hand, next to its slider (applied on ↩ or when leaving the field).
private struct BPMField: View {
    @Binding var value: Double
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .frame(width: 48)
            .focused($focused)
            .onAppear { text = "\(Int(value))" }
            .onChange(of: value) { _, v in if !focused { text = "\(Int(v))" } }
            .onChange(of: focused) { _, f in if !f { apply() } }
            .onSubmit(apply)
    }

    private func apply() {
        let typed = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        if let v = Double(typed) { value = min(max(v.rounded(), 60), 200) }
        text = "\(Int(value))"
    }
}
