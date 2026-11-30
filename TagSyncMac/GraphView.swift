import Charts
import SwiftUI

enum DisplayMode: String, CaseIterable, Identifiable {
    case list, graph, map
    var id: String { rawValue }
    var title: String {
        switch self {
        case .list: "Liste"
        case .graph: "BPM × Clé"
        case .map: "Carte des tags"
        }
    }
    var icon: String {
        switch self {
        case .list: "list.bullet"
        case .graph: "chart.dots.scatter"
        case .map: "circle.hexagongrid"
        }
    }
}

/// What the colour of a point means.
enum ColorBy: String, CaseIterable, Identifiable {
    case genre, energy, style, components, situation, rating
    var id: String { rawValue }
    var title: String {
        switch self {
        case .genre: "Genre"
        case .rating: "Note"
        default: TagCategory(rawValue: rawValue)!.title
        }
    }
    var category: TagCategory? { TagCategory(rawValue: rawValue) }
}

// MARK: – Points

struct GraphPoint: Identifiable, Equatable {
    let id: String
    let x: Double
    let y: Double
    let group: String
    let size: Double
    let title: String
    let subtitle: String
    let isPlaying: Bool
}

enum Palette {
    static let colors: [Color] = [
        Color(red: 0.30, green: 0.60, blue: 1.00), Color(red: 1.00, green: 0.55, blue: 0.20),
        Color(red: 0.35, green: 0.80, blue: 0.45), Color(red: 0.95, green: 0.35, blue: 0.45),
        Color(red: 0.70, green: 0.50, blue: 1.00), Color(red: 1.00, green: 0.80, blue: 0.20),
        Color(red: 0.25, green: 0.80, blue: 0.85), Color(red: 0.95, green: 0.50, blue: 0.80),
    ]
    static let other = Color.gray.opacity(0.55)
    static let none = Color.gray.opacity(0.25)
    static let otherLabel = "Autres"
    static let noneLabel = "Sans valeur"
}

/// Turns tracks into coloured groups: the 8 most common values get a colour, the rest is grey.
struct Grouping {
    let domain: [String]
    let range: [Color]
    private let top: [String]
    private let colorBy: ColorBy

    init(_ tracks: [Track], by colorBy: ColorBy) {
        self.colorBy = colorBy
        var counts: [String: Int] = [:]
        for t in tracks { for v in Self.values(t, colorBy) { counts[v, default: 0] += 1 } }
        let top: [String]
        if colorBy == .rating {
            top = (0...5).reversed().map(Self.stars).filter { counts[$0] != nil }
        } else {
            top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(Palette.colors.count).map(\.key)
        }
        self.top = top
        domain = top + [Palette.otherLabel, Palette.noneLabel]
        range = Array(Palette.colors.prefix(top.count)) + [Palette.other, Palette.none]
    }

    func group(_ t: Track) -> String {
        let values = Self.values(t, colorBy)
        if values.isEmpty { return Palette.noneLabel }
        return values.first(where: top.contains) ?? Palette.otherLabel
    }

    private static func stars(_ n: Int) -> String { n == 0 ? "Pas noté" : String(repeating: "★", count: n) }

    private static func values(_ t: Track, _ by: ColorBy) -> [String] {
        switch by {
        case .genre: return t.genre.isEmpty ? [] : [t.genre]
        case .rating: return [stars(t.rating)]
        default: return t.tags(by.category!)
        }
    }
}

// MARK: – Camelot axis

enum KeyAxis {
    /// 1A → 0, 1B → 1, 2A → 2 … 12B → 23 (wheel order, so mixable keys sit close).
    static func value(_ key: String) -> Double? {
        let k = key.uppercased()
        guard let letter = k.last, letter == "A" || letter == "B", let n = Int(k.dropLast()), (1...12).contains(n)
        else { return nil }
        return Double((n - 1) * 2 + (letter == "B" ? 1 : 0))
    }

    static func label(_ v: Int) -> String { "\(v / 2 + 1)\(v % 2 == 0 ? "A" : "B")" }
}

// MARK: – View

struct GraphView: View {
    let mode: DisplayMode
    var library = Library.shared
    var player = Player.shared
    @AppStorage("graphColorBy") private var colorBy: ColorBy = .genre
    @State private var hovered: GraphPoint?
    @State private var hoverLocation: CGPoint = .zero
    @State private var map: TagMap.Result?

    var body: some View {
        let tracks = library.visibleTracks
        let grouping = Grouping(tracks, by: colorBy)
        let points = mode == .graph ? scatterPoints(tracks, grouping) : mapPoints(tracks, grouping)

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Couleur", selection: $colorBy) {
                    ForEach(ColorBy.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Text(caption(tracks: tracks, shown: points.count))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 10) {
                    ForEach(Array(zip(grouping.domain, grouping.range)), id: \.0) { name, color in
                        HStack(spacing: 4) {
                            Circle().fill(color).frame(width: 8, height: 8)
                            Text(name).lineLimit(1)
                        }
                    }
                }
                .foregroundStyle(.secondary)
            }
            .help("Survole un point pour le voir · clic pour l'écouter")
            .font(.caption)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Group {
                if mode == .map && map == nil {
                    ProgressView("Calcul de la carte…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if points.isEmpty {
                    ContentUnavailableView(mode == .map ? "Aucun morceau tagué ici" : "Aucun morceau avec BPM et clé",
                                           systemImage: "chart.dots.scatter",
                                           description: Text("Change les filtres ou la playlist."))
                } else {
                    PointsChart(mode: mode, points: points, domain: grouping.domain, range: grouping.range,
                                labels: mode == .map ? (map?.labels ?? []) : [],
                                compatibleBand: mode == .graph ? compatibleBand : nil)
                        .equatable()
                        .chartOverlay { proxy in
                            ZStack {
                                if mode == .map, let labels = map?.labels {
                                    tagLabels(labels, proxy: proxy)
                                }
                                overlay(proxy: proxy, points: points, tracks: tracks)
                            }
                        }
                        .padding(12)
                }
            }
        }
        .task(id: mapKey(tracks)) {
            guard mode == .map else { return }
            map = nil
            let input = tracks
            map = await Task.detached(priority: .userInitiated) { TagMap.compute(input) }.value
        }
    }

    private func caption(tracks: [Track], shown: Int) -> String {
        let hidden = tracks.count - shown
        guard hidden > 0 else { return "\(shown) morceaux" }
        return mode == .graph ? "\(shown) morceaux · \(hidden) sans BPM ou clé"
                              : "\(shown) morceaux · \(hidden) sans tag"
    }

    private func mapKey(_ tracks: [Track]) -> Int {
        var h = Hasher()
        h.combine(mode)
        for t in tracks { h.combine(t.id); h.combine(t.allTags) }
        return h.finalize()
    }

    // MARK: Points

    private func scatterPoints(_ tracks: [Track], _ grouping: Grouping) -> [GraphPoint] {
        let playing = player.current?.id
        return tracks.compactMap { t in
            guard t.bpm > 0, let y = KeyAxis.value(t.key) else { return nil }
            return point(t, x: t.bpm, y: y + jitter(t.id, 0.28), grouping, playing)
        }
    }

    private func mapPoints(_ tracks: [Track], _ grouping: Grouping) -> [GraphPoint] {
        guard let map else { return [] }
        let playing = player.current?.id
        return tracks.compactMap { t in
            guard let p = map.positions[t.id] else { return nil }
            return point(t, x: p.x, y: p.y, grouping, playing)
        }
    }

    private func point(_ t: Track, x: Double, y: Double, _ grouping: Grouping, _ playing: String?) -> GraphPoint {
        GraphPoint(id: t.id, x: x, y: y, group: grouping.group(t), size: 18 + Double(t.rating) * 14,
                   title: t.title,
                   subtitle: [t.artist, t.bpmText, t.key, t.tagsText].filter { !$0.isEmpty }.joined(separator: " · "),
                   isPlaying: t.id == playing)
    }

    /// Spreads points that share a key over the height of their row.
    private func jitter(_ id: String, _ amount: Double) -> Double {
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return (Double(h % 1000) / 1000 - 0.5) * 2 * amount
    }

    /// Keys that mix with the playing track, ±6 % BPM around it.
    private var compatibleBand: PointsChart.Band? {
        guard let t = player.current, t.bpm > 0, KeyAxis.value(t.key) != nil else { return nil }
        let rows = Camelot.compatible(with: t.key).compactMap(KeyAxis.value).sorted()
        return .init(bpmMin: t.bpm * 0.94, bpmMax: t.bpm * 1.06, rows: rows)
    }

    /// Tag names drawn where each tag pulls the tracks (on top of the points).
    private func tagLabels(_ labels: [TagMap.Label], proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            let origin = proxy.plotFrame.map { geo[$0].origin } ?? .zero
            ForEach(labels) { l in
                if let pos = proxy.position(for: (x: l.x, y: l.y)) {
                    Text(l.name)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .position(x: pos.x + origin.x, y: pos.y + origin.y)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Hover & click

    private func overlay(proxy: ChartProxy, points: [GraphPoint], tracks: [Track]) -> some View {
        GeometryReader { geo in
            let plot = proxy.plotFrame.map { geo[$0] } ?? .zero
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hoverLocation = location
                        hovered = nearest(to: location, in: points, proxy: proxy, plotOrigin: plot.origin)
                    case .ended:
                        hovered = nil
                    }
                }
                .onTapGesture { location in
                    guard let p = nearest(to: location, in: points, proxy: proxy, plotOrigin: plot.origin),
                          let t = library.byId[p.id] else { return }
                    let order = points.compactMap { library.byId[$0.id] }.sorted { ($0.bpm, $0.key) < ($1.bpm, $1.key) }
                    player.play(t, in: order)
                }
            if let p = hovered {
                HStack(alignment: .top, spacing: 8) {
                    if let t = library.byId[p.id] {
                        ArtworkView(track: t).frame(width: 40, height: 40)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(.callout.weight(.semibold))
                        Text(p.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .frame(maxWidth: 360, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .shadow(radius: 4)
                .fixedSize()
                .position(x: min(max(hoverLocation.x + 12, 170), geo.size.width - 170),
                          y: max(hoverLocation.y - 34, 30))
                .allowsHitTesting(false)
            }
        }
    }

    private func nearest(to location: CGPoint, in points: [GraphPoint], proxy: ChartProxy,
                         plotOrigin: CGPoint) -> GraphPoint? {
        var best: (GraphPoint, CGFloat)?
        for p in points {
            guard let pos = proxy.position(for: (x: p.x, y: p.y)) else { continue }
            let dx = pos.x + plotOrigin.x - location.x, dy = pos.y + plotOrigin.y - location.y
            let d = dx * dx + dy * dy
            if d < (best?.1 ?? 196) { best = (p, d) }    // within 14 pt
        }
        return best?.0
    }
}

// MARK: – Chart (kept separate and Equatable so hovering doesn't redraw 4 000 points)

struct PointsChart: View, Equatable {
    struct Band: Equatable { let bpmMin: Double; let bpmMax: Double; let rows: [Double] }

    let mode: DisplayMode
    let points: [GraphPoint]
    let domain: [String]
    let range: [Color]
    let labels: [TagMap.Label]
    let compatibleBand: Band?

    static func == (a: PointsChart, b: PointsChart) -> Bool {
        a.mode == b.mode && a.points == b.points && a.domain == b.domain && a.labels == b.labels
            && a.compatibleBand == b.compatibleBand
    }

    var body: some View {
        Chart {
            if let band = compatibleBand {
                ForEach(band.rows, id: \.self) { row in
                    RectangleMark(xStart: .value("BPM", band.bpmMin), xEnd: .value("BPM", band.bpmMax),
                                  yStart: .value("Clé", row - 0.5), yEnd: .value("Clé", row + 0.5))
                        .foregroundStyle(Color.accentColor.opacity(0.12))
                }
            }
            ForEach(points) { p in
                PointMark(x: .value("x", p.x), y: .value("y", p.y))
                    .foregroundStyle(by: .value("Groupe", p.group))
                    .symbolSize(p.size)
                    .opacity(0.8)
            }
            if let p = points.first(where: \.isPlaying) {
                PointMark(x: .value("x", p.x), y: .value("y", p.y))
                    .symbol(.circle)
                    .symbolSize(p.size + 160)
                    .foregroundStyle(Color.accentColor)
                    .annotation(position: .top) {
                        Text(p.title).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    }
            }
        }
        .chartForegroundStyleScale(domain: domain, range: range)
        .chartLegend(.hidden)
        .modifier(Axes(mode: mode, points: points))
    }

    private struct Axes: ViewModifier {
        let mode: DisplayMode
        let points: [GraphPoint]

        func body(content: Content) -> some View {
            if mode == .graph {
                let xs = points.map(\.x)
                let lo = (xs.min() ?? 100) - 2, hi = (xs.max() ?? 150) + 2
                content
                    .chartXScale(domain: lo...hi)
                    .chartYScale(domain: -0.6...23.6)
                    .chartXAxisLabel("BPM")
                    .chartYAxis {
                        AxisMarks(values: Array(0..<24)) { v in
                            AxisGridLine()
                            AxisValueLabel { Text(KeyAxis.label(v.as(Int.self) ?? 0)).font(.caption2) }
                        }
                    }
            } else {
                content
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
            }
        }
    }
}

// MARK: – Tag map (PCA of the tag vectors)

/// Places tracks so that tracks sharing tags sit close together: principal component
/// analysis of the track × tag matrix, two first components. Tag names are drawn where
/// each tag pulls the tracks.
enum TagMap {
    struct Label: Identifiable, Equatable { let id: String; let name: String; let x: Double; let y: Double }
    struct Result { let positions: [String: CGPoint]; let labels: [Label] }

    static func compute(_ tracks: [Track]) -> Result {
        // Tags used at least twice, across all categories.
        var counts: [String: Int] = [:]
        for t in tracks { for tag in Set(t.allTags) { counts[tag, default: 0] += 1 } }
        let tags = counts.filter { $0.value >= 2 }.keys.sorted()
        let index = Dictionary(uniqueKeysWithValues: tags.enumerated().map { ($1, $0) })
        let tagged = tracks.filter { t in t.allTags.contains { index[$0] != nil } }
        let n = tagged.count, d = tags.count
        guard n >= 3, d >= 2 else { return Result(positions: [:], labels: []) }

        // Rows normalised so heavily tagged tracks don't dominate, then centred.
        var X = [[Double]](repeating: [Double](repeating: 0, count: d), count: n)
        for (i, t) in tagged.enumerated() {
            let cols = Set(t.allTags.compactMap { index[$0] })
            let w = 1 / Double(cols.count).squareRoot()
            for c in cols { X[i][c] = w }
        }
        var mean = [Double](repeating: 0, count: d)
        for row in X { for c in 0..<d { mean[c] += row[c] / Double(n) } }
        for i in 0..<n { for c in 0..<d { X[i][c] -= mean[c] } }

        // Covariance (d × d) and its two leading eigenvectors by power iteration.
        var C = [[Double]](repeating: [Double](repeating: 0, count: d), count: d)
        for row in X {
            for a in 0..<d where row[a] != 0 {
                for b in 0..<d { C[a][b] += row[a] * row[b] }
            }
        }
        let v1 = leadingEigenvector(C)
        let l1 = rayleigh(C, v1)
        for a in 0..<d { for b in 0..<d { C[a][b] -= l1 * v1[a] * v1[b] } }
        let v2 = leadingEigenvector(C)

        var positions: [String: CGPoint] = [:]
        var maxAbs = 1e-9
        for (i, t) in tagged.enumerated() {
            var x = 0.0, y = 0.0
            for c in 0..<d { x += X[i][c] * v1[c]; y += X[i][c] * v2[c] }
            positions[t.id] = CGPoint(x: x, y: y)
            maxAbs = max(maxAbs, abs(x), abs(y))
        }
        // Spread identical tag sets a little so their points don't stack.
        for (id, p) in positions {
            let (jx, jy) = jitter(id)
            positions[id] = CGPoint(x: p.x + jx * maxAbs * 0.04, y: p.y + jy * maxAbs * 0.04)
        }

        // Labels for the 24 most used tags, scaled into the cloud.
        let loadMax = tags.indices.map { max(abs(v1[$0]), abs(v2[$0])) }.max() ?? 1
        let scale = maxAbs * 0.9 / max(loadMax, 1e-9)
        let labels = tags.indices
            .sorted { counts[tags[$0]]! > counts[tags[$1]]! }
            .prefix(24)
            .map { Label(id: tags[$0], name: tags[$0], x: v1[$0] * scale, y: v2[$0] * scale) }
        return Result(positions: positions, labels: labels)
    }

    private static func leadingEigenvector(_ C: [[Double]]) -> [Double] {
        let d = C.count
        var v = (0..<d).map { 1 + Double($0 % 7) / 10 }
        for _ in 0..<200 {
            var w = [Double](repeating: 0, count: d)
            for a in 0..<d { for b in 0..<d { w[a] += C[a][b] * v[b] } }
            let norm = w.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 1e-12 else { break }
            v = w.map { $0 / norm }
        }
        return v
    }

    private static func rayleigh(_ C: [[Double]], _ v: [Double]) -> Double {
        var s = 0.0
        for a in v.indices { for b in v.indices { s += v[a] * C[a][b] * v[b] } }
        return s
    }

    private static func jitter(_ id: String) -> (Double, Double) {
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return (Double(h % 1000) / 500 - 1, Double((h / 1000) % 1000) / 500 - 1)
    }
}
