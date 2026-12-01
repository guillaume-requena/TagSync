import SwiftUI

struct FilterBar: View {
    @Bindable var library = Library.shared
    @State private var bpmMinText = ""
    @State private var bpmMaxText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Scrolls sideways when the window is narrow instead of making the window's content
            // wider than the window (which cut the sidebar off at launch).
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TagCategory.allCases) { cat in
                    Menu(cat.title) {
                        ForEach(library.myTags[cat] ?? [], id: \.self) { name in
                            Toggle(name, isOn: Binding(
                                get: { library.requiredTags.contains(name) },
                                set: { on in
                                    if on { library.requiredTags.insert(name) } else { library.requiredTags.remove(name) }
                                }))
                        }
                    }
                    .fixedSize()
                }

                Menu(library.genre ?? "Genre") {
                    Button("Tous") { library.genre = nil }
                    Divider()
                    ForEach(library.genres, id: \.self) { g in Button(g) { library.genre = g } }
                }
                .fixedSize()

                Menu(library.label ?? "Label") {
                    Button("Tous") { library.label = nil }
                    Divider()
                    ForEach(library.labels, id: \.self) { l in Button(l) { library.label = l } }
                }
                .fixedSize()

                Menu(library.minRating > 0 ? "≥ \(String(repeating: "★", count: library.minRating))" : "Note") {
                    Button("Toutes") { library.minRating = 0 }
                    ForEach(1...5, id: \.self) { n in
                        Button("≥ " + String(repeating: "★", count: n)) { library.minRating = n }
                    }
                }
                .fixedSize()

                HStack(spacing: 4) {
                    Text("BPM").foregroundStyle(.secondary)
                    TextField("min", text: $bpmMinText).frame(width: 42)
                        .onChange(of: bpmMinText) { _, v in library.bpmMin = Double(v.replacingOccurrences(of: ",", with: ".")) }
                    Text("–").foregroundStyle(.secondary)
                    TextField("max", text: $bpmMaxText).frame(width: 42)
                        .onChange(of: bpmMaxText) { _, v in library.bpmMax = Double(v.replacingOccurrences(of: ",", with: ".")) }
                }
                .textFieldStyle(.roundedBorder)

                if let current = Player.shared.current, !current.key.isEmpty {
                    Button {
                        library.compatibleKey = library.compatibleKey == nil ? current.key : nil
                    } label: {
                        Label("Compatible \(current.key)", systemImage: "dial.medium")
                    }
                    .help("Ne montrer que les morceaux qui se mixent harmoniquement avec celui en cours")
                }

                Spacer()

                if library.hasFilters {
                    Button("Effacer les filtres") {
                        library.clearFilters(); bpmMinText = ""; bpmMaxText = ""
                    }
                }
            }
            .controlSize(.small)
            .padding(.vertical, 1)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Under the toolbar, the system fades scroll views out: in light themes that washed the filters away.
            .scrollEdgeEffectHidden(true, for: .all)

            if !library.requiredTags.isEmpty || library.compatibleKey != nil {
                HStack(spacing: 6) {
                    if let key = library.compatibleKey {
                        Chip(text: "Clé compatible \(key)", color: .green) { library.compatibleKey = nil }
                    }
                    ForEach(library.requiredTags.sorted(), id: \.self) { name in
                        Chip(text: name, color: Theme.accent) { library.requiredTags.remove(name) }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.accent
    var selected = true
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 3) {
                Text(text)
                if selected { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(selected ? color.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
            .foregroundStyle(selected ? color : .secondary)
        }
        .buttonStyle(.plain)
    }
}

/// Lays chips out in rows, wrapping like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); maxX = max(maxX, x)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}
