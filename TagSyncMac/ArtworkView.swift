import AVFoundation
import AppKit
import SwiftUI

/// Cover art embedded in the audio file (ID3 APIC, MP4 covr, …), cached in memory.
enum Artwork {
    private static let cache = NSCache<NSString, NSImage>()
    private static var missing = Set<String>()

    @MainActor
    static func image(for track: Track) async -> NSImage? {
        let key = track.id as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard !missing.contains(track.id), let url = track.fileURL else { return nil }
        let image = await load(url)
        if let image { cache.setObject(image, forKey: key) } else { missing.insert(track.id) }
        return image
    }

    /// A cover was just written into the file: show it without re-reading.
    @MainActor
    static func store(_ image: NSImage, for id: String) {
        cache.setObject(image, forKey: id as NSString)
        missing.remove(id)
    }

    private static func load(_ url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return nil }
        for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork) {
            if let data = try? await item.load(.dataValue), let image = NSImage(data: data) { return image }
        }
        return nil
    }
}

struct ArtworkView: View {
    let track: Track
    var iconSize: CGFloat = 40
    var corner: CGFloat = 8
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner).fill(Color.secondary.opacity(0.12))
            if let shown = image ?? Covers.shared.images[track.id] {
                Image(nsImage: shown).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: iconSize)).foregroundStyle(.tertiary)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .task(id: track.id) {
            image = nil
            image = await Artwork.image(for: track)
            if image == nil { _ = Covers.shared.cached(track) }
        }
    }
}
