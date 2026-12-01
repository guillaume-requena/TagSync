import SwiftUI

/// Left column of Artistes / Albums / Genres / Labels: pick one, its tracks show on the right.
struct BrowseColumn: View {
    let kind: BrowseKind
    @Bindable var library = Library.shared
    @State private var filter = ""

    var body: some View {
        let all = library.groups(kind)
        let words = filter.lowercased().split(separator: " ").map(String.init)
        let shown = words.isEmpty ? all : all.filter { g in
            let hay = (g.id.isEmpty ? kind.noneTitle : g.id).lowercased()
            return words.allSatisfy(hay.contains)
        }
        VStack(spacing: 0) {
            TextField("Filtrer les \(kind.title.lowercased())", text: $filter)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .padding(8)
            Divider()
            ScrollViewReader { scroller in
                List(selection: Binding(
                    get: { library.browseSelection[kind] },
                    set: { library.browseSelection[kind] = $0 })) {
                    ForEach(shown) { g in
                        BrowseRow(kind: kind, group: g).tag(g.id)
                    }
                }
                .listStyle(.inset)
                .themeBackground(Theme.shared.current.panel)
                .onAppear {
                    if let v = library.browseSelection[kind] { scroller.scrollTo(v, anchor: .center) }
                }
            }
            Divider()
            Text("\(all.count) \(kind.title.lowercased())")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.vertical, 5)
        }
    }
}

private struct BrowseRow: View {
    let kind: BrowseKind
    let group: BrowseGroup

    var body: some View {
        HStack(spacing: 10) {
            switch kind {
            case .albums, .artists:
                if let t = group.tracks.first {
                    ArtworkView(track: t, iconSize: 12, corner: kind == .artists ? 17 : 4)
                        .frame(width: 34, height: 34)
                        .clipShape(kind == .artists ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4)))
                }
            case .labels:
                LabelLogo(name: group.id, size: 30)
            case .genres:
                Image(systemName: kind.icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(group.id.isEmpty ? kind.noneTitle : group.id)
                    .lineLimit(1)
                    .foregroundStyle(group.id.isEmpty ? .secondary : .primary)
                if kind == .albums, let artist = albumArtist {
                    Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text("\(group.tracks.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, kind == .genres || kind == .labels ? 2 : 0)
    }

    /// The album's artist, or « Artistes divers » when its tracks don't share one.
    private var albumArtist: String? {
        let artists = Set(group.tracks.map(\.artist).filter { !$0.isEmpty })
        if artists.count == 1 { return artists.first }
        return artists.isEmpty ? nil : "Artistes divers"
    }
}

/// A label's logo (LabelLogos.xcassets, shared with the iPhone), or a plain record icon.
struct LabelLogo: View {
    let name: String
    var size: CGFloat = 30

    var body: some View {
        Group {
            if let asset = KnownLabels.logos[name], let image = NSImage(named: asset) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.secondary.opacity(0.12)
                    Image(systemName: BrowseKind.labels.icon)
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}
