import Combine
import Foundation
import Photos
import UIKit

/// A track seen in a screenshot of a music player, kept so the user knows what to get.
struct WishlistEntry: Codable, Identifiable, Equatable {
    let id: UUID
    /// The screenshot's `PHAsset.localIdentifier`.
    let assetID: String
    let shotDate: Date
    let foundAt: Date
    var title: String
    var artist: String
    var app: PlayerApp
    /// File name of the screenshot's thumbnail, next to the list.
    let thumbnail: String
}

/// « À télécharger »: the screenshots read so far, and the tracks found in them.
///
/// iOS gives no way to read photos continuously in the background, so the scan runs when the
/// app opens or comes back, and on pull to refresh. Each scan reads only the screenshots
/// taken since the last one it read.
@MainActor
final class WishlistStore: ObservableObject {
    static let shared = WishlistStore()

    @Published private(set) var entries: [WishlistEntry] = []
    /// Entries whose track is already in the music library.
    @Published private(set) var inLibrary: Set<UUID> = []
    @Published private(set) var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var isScanning = false
    @Published private(set) var scanned = 0
    @Published private(set) var toScan = 0
    @Published private(set) var lastOpened = Date.distantPast

    /// Screenshots the user removed: never listed again.
    private var dismissed: Set<String> = []
    /// Creation date of the last screenshot read; the next scan starts after it.
    private var lastShotDate: Date?
    private var scanTask: Task<Void, Never>?
    private var librarySubscription: AnyCancellable?


    var canRead: Bool { authorization == .authorized || authorization == .limited }
    /// Found since the list was last opened: lights the toolbar button.
    var newCount: Int { entries.filter { $0.foundAt > lastOpened }.count }

    private init() {
        load()
        librarySubscription = MusicLibrary.shared.$tracks
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshMatches() }
        refreshMatches()
    }

    // MARK: Scanning

    /// Scans if the photo library is already allowed. Never asks: the question waits until
    /// the user opens the list.
    func scanIfAllowed() {
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard canRead else { return }
        Task { await scan() }
    }

    func requestAccess() async {
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if canRead { await scan() }
    }

    /// Reads the new screenshots. Returns once they're all read, so pull to refresh can wait.
    func scan() async {
        guard canRead else { return }
        if let scanTask { return await scanTask.value }
        let task = Task { await runScan() }
        scanTask = task
        await task.value
        scanTask = nil
    }

    private func runScan() async {
        isScanning = true
        defer { isScanning = false }

        // Screenshots from the last six months only, and of those only the ones not read yet.
        // A fetch result loads its assets as they're asked for, so thousands cost nothing up front.
        let window = Date().addingTimeInterval(-Self.windowDays * 86_400)
        let assets = Self.screenshots(after: max(lastShotDate ?? window, window))
        scanned = 0
        toScan = assets.count
        guard assets.count > 0 else { return }

        var found = false
        // A few at a time: Vision keeps the Neural Engine busy while Photos loads the next ones.
        // Each group is kept in order, so the last date read never skips one.
        var start = 0
        while start < assets.count {
            let group = (start..<min(start + Self.parallelReads, assets.count)).map { assets.object(at: $0) }
            start += group.count
            let toRead = group.filter { asset in
                !dismissed.contains(asset.localIdentifier)
                    && !entries.contains { $0.assetID == asset.localIdentifier }
            }
            let read = await withTaskGroup(of: (String, WishlistEntry?).self) { tasks in
                for asset in toRead { tasks.addTask { (asset.localIdentifier, await Self.read(asset)) } }
                var read: [String: WishlistEntry] = [:]
                for await (id, entry) in tasks { if let entry { read[id] = entry } }
                return read
            }
            for asset in group {
                guard let entry = read[asset.localIdentifier] else { continue }
                // Removed while it was being read: let it go.
                if dismissed.contains(asset.localIdentifier) {
                    try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(entry.thumbnail))
                } else {
                    entries.append(entry)
                    found = true
                }
            }
            entries.sort { $0.shotDate > $1.shotDate }
            if let date = group.last?.creationDate { lastShotDate = date }
            scanned += group.count
            // Saved as it goes: a long scan cut short starts again where it stopped.
            if scanned % 20 < Self.parallelReads {
                save()
                if found { refreshMatches(); found = false }
            }
        }
        save()
        if found { refreshMatches() }
    }

    /// Screenshots read at the same time.
    private static let parallelReads = 4

    /// How far back a scan looks: older screenshots are never read.
    private static let windowDays: Double = 183

    private static func screenshots(after date: Date) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0 AND creationDate > %@",
                                        PHAssetMediaSubtype.photoScreenshot.rawValue, date as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return PHAsset.fetchAssets(with: .image, options: options)
    }

    /// Off the main thread. A quick, rough read of a small copy first: most screenshots have
    /// no player and stop there. Only the others are loaded bigger and read properly.
    nonisolated private static func read(_ asset: PHAsset) async -> WishlistEntry? {
        // The copy already on the phone when there is one: an iCloud download is slow.
        var quick = await ScreenshotReader.image(for: asset, side: ScreenshotReader.quickSide, network: false)
        if quick == nil { quick = await ScreenshotReader.image(for: asset, side: ScreenshotReader.quickSide) }
        guard let quickImage = quick?.cgImage,
              PlayerDetector.mightBePlayer(ScreenshotReader.lines(in: quickImage, fast: true)) else { return nil }

        guard let image = await ScreenshotReader.image(for: asset, side: ScreenshotReader.ocrSide),
              let cgImage = image.cgImage else { return nil }
        guard let detection = PlayerDetector.detect(ScreenshotReader.lines(in: cgImage)) else { return nil }

        let id = UUID()
        let thumbnail = "\(id.uuidString).jpg"
        if let data = ScreenshotReader.thumbnail(of: image) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent(thumbnail))
        }
        return WishlistEntry(id: id, assetID: asset.localIdentifier,
                             shotDate: asset.creationDate ?? Date(), foundAt: Date(),
                             title: detection.title, artist: detection.artist,
                             app: detection.app, thumbnail: thumbnail)
    }

    // MARK: Editing

    func update(_ id: UUID, title: String, artist: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[i].artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
        refreshMatches()
    }

    func remove(_ ids: Set<UUID>) {
        let gone = entries.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        for entry in gone {
            dismissed.insert(entry.assetID)
            try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(entry.thumbnail))
        }
        entries.removeAll { ids.contains($0.id) }
        inLibrary.subtract(ids)
        save()
    }

    func markOpened() {
        lastOpened = Date()
        save()
    }

    func thumbnailURL(for entry: WishlistEntry) -> URL {
        Self.folder.appendingPathComponent(entry.thumbnail)
    }

    // MARK: Library matches

    /// Compares every entry with the library away from the main thread: thousands of tracks.
    func refreshMatches() {
        let library = MusicLibrary.shared.tracks.map { (title: $0.title, artist: $0.artist) }
        let items = entries.map { (id: $0.id, title: $0.title, artist: $0.artist) }
        guard !library.isEmpty, !items.isEmpty else { inLibrary = []; return }
        Task.detached(priority: .utility) { [weak self] in
            let matcher = LibraryMatcher(library)
            let found = Set(items.filter { matcher.contains(title: $0.title, artist: $0.artist) }.map(\.id))
            await MainActor.run { self?.inLibrary = found }
        }
    }

    // MARK: Saving

    private struct Saved: Codable {
        var entries: [WishlistEntry]
        var dismissed: Set<String>
        var lastShotDate: Date?
        var lastOpened: Date
        /// 2 once the scan looks six months back. Lists saved before only looked 60 days back:
        /// their scan starts over, keeping the entries and the removed ones.
        var scanVersion: Int?
    }

    /// In Documents, so the list also shows in the Files app. The folder keeps the feature's
    /// first name so lists already saved are still found.
    nonisolated private static let folder = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sons à télécharger", isDirectory: true)
    private static var file: URL { folder.appendingPathComponent("liste.json") }

    private func load() {
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        entries = saved.entries
        dismissed = saved.dismissed
        lastShotDate = saved.scanVersion == 2 ? saved.lastShotDate : nil
        lastOpened = saved.lastOpened
    }

    private func save() {
        let saved = Saved(entries: entries, dismissed: dismissed, lastShotDate: lastShotDate, lastOpened: lastOpened,
                          scanVersion: 2)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}
