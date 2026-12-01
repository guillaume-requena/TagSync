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

// MARK: – Zoom & pan

struct Viewport: Equatable {
    var x: ClosedRange<Double>
    var y: ClosedRange<Double>

    func contains(_ px: Double, _ py: Double) -> Bool {
        let mx = (x.upperBound - x.lowerBound) * 0.02, my = (y.upperBound - y.lowerBound) * 0.02
        return px >= x.lowerBound - mx && px <= x.upperBound + mx && py >= y.lowerBound - my && py <= y.upperBound + my
    }
}

/// What part of the graph is on screen. nil viewport = everything.
@MainActor
@Observable
final class ChartNav {
    var viewport: Viewport?
    var full = Viewport(x: 0...1, y: 0...1)
    var plot: CGRect = .zero          // plot area, in the overlay's coordinates
    var pointer: CGPoint?             // mouse position over the plot, if any

    var current: Viewport { viewport ?? full }

    private func span(_ r: ClosedRange<Double>) -> Double { r.upperBound - r.lowerBound }

    func data(at p: CGPoint, in v: Viewport) -> (Double, Double) {
        guard plot.width > 0, plot.height > 0 else {
            return ((v.x.lowerBound + v.x.upperBound) / 2, (v.y.lowerBound + v.y.upperBound) / 2)
        }
        let fx = (p.x - plot.minX) / plot.width, fy = (p.y - plot.minY) / plot.height
        return (v.x.lowerBound + fx * span(v.x), v.y.upperBound - fy * span(v.y))
    }

    /// factor > 1 zooms in, keeping the data under `p` (or the centre) in place.
    func zoom(from v: Viewport, factor: Double, at p: CGPoint?) {
        let (ax, ay) = p.map { data(at: $0, in: v) }
            ?? ((v.x.lowerBound + v.x.upperBound) / 2, (v.y.lowerBound + v.y.upperBound) / 2)
        let f = max(factor, 0.05)
        set(Viewport(x: scaled(v.x, around: ax, by: f, within: full.x),
                     y: scaled(v.y, around: ay, by: f, within: full.y)))
    }

    /// Moves the view by a drag / scroll translation in points (content follows the fingers).
    func pan(from v: Viewport, by t: CGSize) {
        guard plot.width > 0, plot.height > 0 else { return }
        let dx = -t.width / plot.width * span(v.x), dy = t.height / plot.height * span(v.y)
        set(Viewport(x: (v.x.lowerBound + dx)...(v.x.upperBound + dx),
                     y: (v.y.lowerBound + dy)...(v.y.upperBound + dy)))
    }

    private func scaled(_ r: ClosedRange<Double>, around a: Double, by f: Double,
                        within b: ClosedRange<Double>) -> ClosedRange<Double> {
        let newSpan = min(max(span(r) / f, span(b) / 60), span(b))
        let lo = a - (a - r.lowerBound) * newSpan / span(r)
        return lo...(lo + newSpan)
    }

    private func clamped(_ r: ClosedRange<Double>, _ b: ClosedRange<Double>) -> ClosedRange<Double> {
        if span(r) >= span(b) * 0.999 { return b }
        let lo = min(max(r.lowerBound, b.lowerBound), b.upperBound - span(r))
        return lo...(lo + span(r))
    }

    private func set(_ v: Viewport) {
        let x = clamped(v.x, full.x), y = clamped(v.y, full.y)
        viewport = (x == full.x && y == full.y) ? nil : Viewport(x: x, y: y)
    }
}

// MARK: – View

struct GraphView: View {
    let mode: DisplayMode
    @Binding var selection: Set<Track.ID>
    var library = Library.shared
    var player = Player.shared
    @AppStorage("graphColorBy") private var colorBy: ColorBy = .genre
    @AppStorage("displayMode") private var displayMode: DisplayMode = .list
    @State private var hovered: GraphPoint?
    @State private var hoverLocation: CGPoint = .zero
    @State private var map: TagMap.Result?
    @State private var nav = ChartNav()
    @State private var dragStart: Viewport?
    @State private var pinchStart: Viewport?
    @State private var scrollMonitor: Any?

    var body: some View {
        let tracks = library.visibleTracks
        let grouping = Grouping(tracks, by: colorBy)
        let allPoints = mode == .graph ? scatterPoints(tracks, grouping) : mapPoints(tracks, grouping)
        let full = fullViewport(allPoints)
        let view = nav.viewport ?? full
        let points = nav.viewport == nil ? allPoints : allPoints.filter { view.contains($0.x, $0.y) }

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Couleur", selection: $colorBy) {
                    ForEach(ColorBy.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Text(caption(tracks: tracks, shown: allPoints.count))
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
                .layoutPriority(-1)
                zoomButtons.fixedSize().layoutPriority(1)
            }
            .help("Survole un point pour le voir · clic pour l'écouter · glisser ou 2 doigts pour se déplacer · pincer ou ⌘ + molette pour zoomer")
            .font(.caption)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Group {
                if mode == .map && map == nil {
                    ProgressView("Calcul de la carte…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if allPoints.isEmpty {
                    ContentUnavailableView {
                        Label(mode == .map ? "Aucun morceau tagué ici" : "Aucun morceau avec BPM et clé",
                              systemImage: "chart.dots.scatter")
                    } description: {
                        Text(tracks.isEmpty
                             ? (library.hasFilters ? "Les filtres cachent tous les morceaux." : "Cette liste est vide.")
                             : "\(tracks.count) morceau\(tracks.count > 1 ? "x" : "") ici, mais \(mode == .map ? "sans tag" : "sans BPM ou clé"). La vue liste les montre tous.")
                    } actions: {
                        if library.hasFilters { Button("Effacer les filtres") { library.clearFilters() } }
                        Button("Voir la liste") { displayMode = .list }
                    }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    PointsChart(mode: mode, points: points, domain: grouping.domain, range: grouping.range,
                                labels: mode == .map ? (map?.labels ?? []) : [],
                                compatibleBand: mode == .graph ? compatibleBand : nil,
                                xDomain: view.x, yDomain: view.y)
                        .equatable()
                        .chartOverlay { proxy in
                            ZStack {
                                if mode == .map, let labels = map?.labels {
                                    tagLabels(labels.filter { view.contains($0.x, $0.y) }, proxy: proxy)
                                }
                                overlay(proxy: proxy, points: points, tracks: tracks)
                            }
                        }
                        .padding(12)
                }
            }
        }
        .onChange(of: full, initial: true) { _, f in nav.full = f }
        .onChange(of: mode) { _, _ in nav.viewport = nil }
        .onChange(of: library.source) { _, _ in nav.viewport = nil }
        .onAppear(perform: installScrollMonitor)
        .onDisappear {
            if let m = scrollMonitor { NSEvent.removeMonitor(m) }
            scrollMonitor = nil
        }
        // The map is laid out from the whole library (not the playlist, search or filters): it stays
        // put, a small set still has enough tags to place its tracks, and filtered tracks show where
        // they sit in it.
        .task(id: mapKey(library.tracks)) {
            guard mode == .map else { return }
            map = nil
            let input = library.tracks
            let result = await Task.detached(priority: .userInitiated) { TagMap.compute(input) }.value
            guard !Task.isCancelled else { return }   // a newer layout is on its way
            map = result
        }
    }

    private var zoomButtons: some View {
        HStack(spacing: 2) {
            Button { nav.zoom(from: nav.current, factor: 1 / 1.6, at: nil) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(nav.viewport == nil)
                .help("Dézoomer")
            Button { nav.zoom(from: nav.current, factor: 1.6, at: nil) } label: { Image(systemName: "plus.magnifyingglass") }
                .help("Zoomer")
            Button { nav.viewport = nil } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .disabled(nav.viewport == nil)
                .help("Tout voir")
        }
        .buttonStyle(.borderless)
        .font(.body)
    }

    /// Everything, with a small margin (map) or the BPM range ± 2 and all 24 keys (graph).
    private func fullViewport(_ points: [GraphPoint]) -> Viewport {
        let xs = points.map(\.x), ys = points.map(\.y)
        if mode == .graph {
            return Viewport(x: ((xs.min() ?? 100) - 2)...((xs.max() ?? 150) + 2), y: -0.6...23.6)
        }
        let lx = map?.labels.map(\.x) ?? [], ly = map?.labels.map(\.y) ?? []
        let ax = xs + lx, ay = ys + ly
        let x0 = ax.min() ?? -1, x1 = ax.max() ?? 1, y0 = ay.min() ?? -1, y1 = ay.max() ?? 1
        let mx = max((x1 - x0) * 0.06, 1e-6), my = max((y1 - y0) * 0.06, 1e-6)
        return Viewport(x: (x0 - mx)...(x1 + mx), y: (y0 - my)...(y1 + my))
    }

    /// Trackpad two-finger scroll / mouse wheel over the plot: pan; with ⌘, ⌥ or ⌃: zoom.
    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        let nav = self.nav
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated {
                guard let p = nav.pointer else { return event }
                let k: Double = event.hasPreciseScrollingDeltas ? 1 : 12
                let dx = Double(event.scrollingDeltaX) * k, dy = Double(event.scrollingDeltaY) * k
                if !event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                    nav.zoom(from: nav.current, factor: exp(dy * 0.01), at: p)
                } else {
                    nav.pan(from: nav.current, by: CGSize(width: dx, height: dy))
                }
                return nil
            }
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
            ZStack(alignment: .topLeading) {
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onChange(of: plot, initial: true) { _, r in nav.plot = r }
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { v in
                            if dragStart == nil { dragStart = nav.current; hovered = nil }
                            nav.pan(from: dragStart!, by: v.translation)
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { v in
                            if pinchStart == nil { pinchStart = nav.current }
                            nav.zoom(from: pinchStart!, factor: v.magnification, at: v.startLocation)
                        }
                        .onEnded { _ in pinchStart = nil }
                )
                .onTapGesture { location in
                    guard let p = nearest(to: location, in: points, proxy: proxy, plotOrigin: plot.origin),
                          let t = library.byId[p.id] else { return }
                    let order = points.compactMap { library.byId[$0.id] }.sorted { ($0.bpm, $0.key) < ($1.bpm, $1.key) }
                    selection = [t.id]
                    player.play(t, in: order)
                }
            // A handle under the point you're over: dragging from a point drags the track (drop it on a
            // set in the sidebar); dragging anywhere else moves the graph.
            if let p = hovered, let t = library.byId[p.id], let pos = proxy.position(for: (x: p.x, y: p.y)) {
                Circle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: 24, height: 24)
                    .position(x: pos.x + plot.origin.x, y: pos.y + plot.origin.y)
                    .onTapGesture {
                        let order = points.compactMap { library.byId[$0.id] }.sorted { ($0.bpm, $0.key) < ($1.bpm, $1.key) }
                        selection = [t.id]
                        player.play(t, in: order)
                    }
                    .draggable(t.id) { DragPreview(track: t) }
            }
            if let p = hovered {
                HStack(alignment: .top, spacing: 8) {
                    if let t = library.byId[p.id] {
                        ArtworkView(track: t).frame(width: 40, height: 40)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if p.isPlaying {
                            Label("En lecture", systemImage: "speaker.wave.2.fill")
                                .font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                        }
                        Text(p.title).font(.callout.weight(.semibold)).lineLimit(2)
                        Text(p.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(width: 240, alignment: .leading)
                }
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .shadow(radius: 4)
                .fixedSize()
                .position(x: min(max(hoverLocation.x + 12, 170), geo.size.width - 170),
                          y: max(hoverLocation.y - 34, 30))
                .allowsHitTesting(false)
            }
            }
            // On the whole overlay, so moving onto the drag handle doesn't count as leaving.
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hoverLocation = location
                    nav.pointer = plot.contains(location) ? location : nil
                    hovered = dragStart == nil
                        ? nearest(to: location, in: points, proxy: proxy, plotOrigin: plot.origin) : nil
                case .ended:
                    hovered = nil
                    nav.pointer = nil
                }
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
    let xDomain: ClosedRange<Double>
    let yDomain: ClosedRange<Double>

    static func == (a: PointsChart, b: PointsChart) -> Bool {
        a.mode == b.mode && a.points == b.points && a.domain == b.domain && a.labels == b.labels
            && a.compatibleBand == b.compatibleBand && a.xDomain == b.xDomain && a.yDomain == b.yDomain
    }

    var body: some View {
        Chart {
            if let band = compatibleBand {
                ForEach(band.rows, id: \.self) { row in
                    RectangleMark(xStart: .value("BPM", band.bpmMin), xEnd: .value("BPM", band.bpmMax),
                                  yStart: .value("Clé", row - 0.5), yEnd: .value("Clé", row + 0.5))
                        .foregroundStyle(Theme.accent.opacity(0.12))
                }
            }
            ForEach(points) { p in
                PointMark(x: .value("x", p.x), y: .value("y", p.y))
                    .foregroundStyle(by: .value("Groupe", p.group))
                    .symbolSize(p.size)
                    .opacity(0.8)
            }
            if let p = points.first(where: \.isPlaying) {
                // Playing track: a big ringed dot with a soft halo, no text (hover it for details).
                PointMark(x: .value("x", p.x), y: .value("y", p.y))
                    .symbol(.circle)
                    .symbolSize(900)
                    .foregroundStyle(Theme.accent.opacity(0.22))
                PointMark(x: .value("x", p.x), y: .value("y", p.y))
                    .symbol(.circle)
                    .symbolSize(300)
                    .foregroundStyle(Color.white)
                PointMark(x: .value("x", p.x), y: .value("y", p.y))
                    .symbol(.circle)
                    .symbolSize(190)
                    .foregroundStyle(Theme.accent)
            }
        }
        .chartForegroundStyleScale(domain: domain, range: range)
        .chartLegend(.hidden)
        .chartPlotStyle { $0.clipped() }
        .modifier(Axes(mode: mode, x: xDomain, y: yDomain))
    }

    private struct Axes: ViewModifier {
        let mode: DisplayMode
        let x: ClosedRange<Double>
        let y: ClosedRange<Double>

        func body(content: Content) -> some View {
            if mode == .graph {
                let keys = (0..<24).filter { y.contains(Double($0)) }
                content
                    .chartXScale(domain: x)
                    .chartYScale(domain: y)
                    .chartXAxisLabel("BPM")
                    .chartYAxis {
                        AxisMarks(values: keys) { v in
                            AxisGridLine()
                            AxisValueLabel { Text(KeyAxis.label(v.as(Int.self) ?? 0)).font(.caption2) }
                        }
                    }
            } else {
                content
                    .chartXScale(domain: x)
                    .chartYScale(domain: y)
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
