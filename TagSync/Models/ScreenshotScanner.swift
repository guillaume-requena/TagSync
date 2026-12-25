import Foundation
import Photos
import UIKit
import Vision

// Reads a screenshot on the device and guesses whether it shows a music player, and which
// track. Everything here is pure guesswork from the text on screen: Vision gives the lines
// and where they sit, the rules below pick the title and the artist.

enum PlayerApp: String, Codable {
    case soundcloud = "SoundCloud"
    case spotify    = "Spotify"
    case appleMusic = "Apple Music"
    case shazam     = "Shazam"
    case beatport   = "Beatport"
    case bandcamp   = "Bandcamp"
    case youtube    = "YouTube"
    case instagram  = "Instagram"
    case lockScreen = "Écran verrouillé"
    case other      = "Lecteur"
}

/// One line of text, its box normalised to 0…1 with the origin at the top left.
struct OCRLine {
    let text: String
    let rect: CGRect
    var lower: String { text.lowercased() }
}

struct PlayerDetection: Equatable {
    var title: String
    var artist: String
    var app: PlayerApp
}

enum PlayerDetector {

    static func detect(_ lines: [OCRLine]) -> PlayerDetection? {
        let app = markedApp(in: lines) ?? (isLockScreen(lines) ? .lockScreen : nil)
        let content = lines.filter(isContent)
        guard !content.isEmpty else { return nil }

        var pair: (title: String, artist: String)?
        if app == .instagram {
            // A reel is a player only when its audio line names a song: « artist · title ».
            pair = separatorPair(lines)
        } else {
            // App names alone show up anywhere (an article, a product page): a player needs
            // its time row or words only a player shows.
            let rowY = progressRowY(in: lines)
            guard rowY != nil || hasPlayerWords(lines) else { return nil }
            switch app {
            case .soundcloud: pair = topLeftPair(content)
            case .shazam:     pair = largestPair(content, all: lines)
            default:          break
            }
            if pair == nil, let rowY { pair = abovePair(content, rowY: rowY) }
            if pair == nil { pair = largestPair(content, all: lines) }
        }

        guard let pair else { return nil }
        let title = clean(pair.title)
        guard looksLikeName(title) else { return nil }
        let artist = clean(pair.artist)
        return PlayerDetection(title: title, artist: looksLikeName(artist) ? artist : "", app: app ?? .other)
    }

    /// Cheap check on a quick, rough read: is it worth reading this screenshot properly?
    /// Lenient, as the quick read misses letters; `detect` decides afterwards.
    static func mightBePlayer(_ lines: [OCRLine]) -> Bool {
        if lines.contains(where: { $0.rect.midY > 0.08 && timeCount($0.text) > 0 }) { return true }
        let texts = lines.map(\.lower)
        return markers.contains { _, words in texts.contains { t in words.contains { t.contains($0) } } }
            || texts.contains { t in playerWords.contains { t.contains($0) } }
    }

    /// A sentence of a text post or a paragraph is not a title.
    private static func looksLikeName(_ text: String) -> Bool {
        text.count >= 2 && text.count <= 60 && text.split(separator: " ").count <= 8
    }

    // MARK: Is it a player?

    /// Which app it is. These words only tell the app apart: on their own they don't make a
    /// screenshot a player.
    private static let markers: [(PlayerApp, [String])] = [
        (.soundcloud, ["soundcloud", "behind this track", "comment...", "comment…", "commenter…",
                       "commenter..."]),
        (.shazam,     ["shazam"]),
        (.spotify,    ["spotify", "playing from", "lecture depuis", "lecture à partir",
                       "lyrics preview", "aperçu des paroles"]),
        (.appleMusic, ["apple music", "dolby atmos", "lossless", "sans perte"]),
        (.beatport,   ["beatport"]),
        (.bandcamp,   ["bandcamp", "name your price", "buy digital"]),
        (.instagram,  ["original audio", "son original", "audio original", "use audio",
                       "utiliser l'audio", "reels", "ajouter un commentaire", "add a comment"]),
        (.youtube,    ["youtube"]),
    ]

    /// Words only a player shows, enough on their own when the time row isn't there.
    private static let playerWords = [
        "behind this track", "playing from", "lecture depuis", "lecture à partir", "lyrics preview",
        "aperçu des paroles", "shazamé", "shazamed", "name your price", "buy digital",
        "open in apple music", "ouvrir dans apple music", "open in spotify", "ouvrir dans spotify",
    ]

    private static func markedApp(in lines: [OCRLine]) -> PlayerApp? {
        let texts = lines.map(\.lower)
        for (app, words) in markers where texts.contains(where: { t in words.contains { t.contains($0) } }) {
            return app
        }
        return nil
    }

    private static let clockRegex = try! NSRegularExpression(pattern: #"^\d{1,2}:\d{2}$"#)
    private static let dateRegex = try! NSRegularExpression(
        pattern: #"\b(lun|mar|mer|jeu|ven|sam|dim|mon|tue|wed|thu|fri|sat|sun)[a-z.]*\s+\d{1,2}\b"#,
        options: .caseInsensitive)

    /// The Lock Screen's player, the most common screenshot of a track to get: the clock and
    /// the day's date at the top. Only names the source: the time row still has to be there.
    private static func isLockScreen(_ lines: [OCRLine]) -> Bool {
        func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
            regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        let top = lines.filter { $0.rect.midY < 0.25 }
        return top.contains { matches(clockRegex, $0.text.trimmingCharacters(in: .whitespaces)) }
            && top.contains { matches(dateRegex, $0.text) }
    }

    private static func hasPlayerWords(_ lines: [OCRLine]) -> Bool {
        lines.contains { line in playerWords.contains { line.lower.contains($0) } }
    }

    private static let timeRegex = try! NSRegularExpression(pattern: #"(?<![\d:])-?\d{1,2}:[0-5]\d(?![\d:])"#)

    private static func times(_ text: String) -> [String] {
        timeRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func timeCount(_ text: String) -> Int { times(text).count }

    /// Elapsed then total (or time left, « -3:21 »). Two round times like « 10:00 » and
    /// « 11:00 » are a calendar, not a track.
    private static func isProgress(_ left: String, _ right: String) -> Bool {
        func seconds(_ t: String) -> Int {
            let parts = t.trimmingCharacters(in: CharacterSet(charactersIn: "-")).split(separator: ":")
            return (Int(parts[0]) ?? 0) * 60 + (Int(parts[1]) ?? 0)
        }
        if left.hasSuffix(":00") && right.hasSuffix(":00") { return false }
        return right.hasPrefix("-") || seconds(left) <= seconds(right)
    }

    /// Where the player's elapsed and total times sit (« 0:03 | 4:45 »): two times on one line,
    /// or on the same row at both ends. Times on different rows are a chat, not a player.
    private static func progressRowY(in lines: [OCRLine]) -> CGFloat? {
        let timed = lines.filter { $0.rect.midY > 0.25 && timeCount($0.text) > 0 }
        for line in timed {
            let found = times(line.text)
            if found.count >= 2, isProgress(found[0], found[1]) { return line.rect.midY }
        }
        for (i, a) in timed.enumerated() {
            for b in timed[(i + 1)...]
            where abs(a.rect.midY - b.rect.midY) < 0.03 && abs(a.rect.midX - b.rect.midX) > 0.3 {
                let (left, right) = a.rect.midX < b.rect.midX ? (a, b) : (b, a)
                if let l = times(left.text).first, let r = times(right.text).first, isProgress(l, r) {
                    return (a.rect.midY + b.rect.midY) / 2
                }
            }
        }
        return nil
    }

    // MARK: Which lines can be a name

    /// Buttons, counters and app names that sit near the names on a player.
    private static let noise: Set<String> = [
        "behind this track", "lyrics", "paroles", "up next", "next up", "à suivre", "shuffle",
        "aléatoire", "repeat", "share", "partager", "follow", "following", "suivre", "abonné",
        "subscribe", "s'abonner", "lte", "4g", "5g", "wi-fi", "now playing", "en cours de lecture",
        "original audio", "son original", "audio original", "connect", "devices", "appareils",
        "save", "enregistrer", "buy", "acheter", "buy now", "add to cart", "ajouter au panier",
        "explicit", "dolby atmos", "lossless", "sans perte", "spotify", "soundcloud", "apple music",
        "youtube", "youtube music", "shazam", "bandcamp", "beatport", "instagram", "reels",
        "listen", "écouter", "play", "lecture", "pause", "more", "plus", "next", "suivant",
        "previous", "précédent", "queue", "file d'attente", "related tracks", "titres similaires",
        "playlist", "album", "single", "ep", "radio", "live", "comments", "commentaires",
    ]
    private static let noisePrefixes = [
        "comment", "commenter", "add a comment", "ajouter un commentaire", "playing from",
        "lecture depuis", "lecture à partir", "open in", "ouvrir dans", "lyrics preview",
        "aperçu des paroles",
    ]

    private static func isContent(_ line: OCRLine) -> Bool {
        // The status bar on top, the home bar and tab bar below.
        guard line.rect.midY > 0.06, line.rect.midY < 0.95 else { return false }
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2, timeCount(text) == 0 else { return false }
        // Like counts and play counts.
        guard text.rangeOfCharacter(from: .letters) != nil else { return false }
        let lower = text.lowercased()
        if noise.contains(lower) { return false }
        if noisePrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        return true
    }

    // MARK: Picking the title and the artist

    /// SoundCloud's full player: title, then artist, in the top left corner.
    private static func topLeftPair(_ content: [OCRLine]) -> (String, String)? {
        let corner = content
            .filter { $0.rect.minX < 0.45 && $0.rect.midY < 0.4 }
            .sorted { $0.rect.midY < $1.rect.midY }
        guard let title = corner.first else { return nil }
        let artist = corner.dropFirst().first { $0.rect.midY - title.rect.midY < 0.08 }
        return (title.text, artist?.text ?? "")
    }

    /// Spotify, Apple Music and most players: title, then artist, just above the time row.
    private static func abovePair(_ content: [OCRLine], rowY: CGFloat) -> (String, String)? {
        let above = content
            .filter { $0.rect.midY < rowY && $0.rect.midY > rowY - 0.3 }
            .sorted { $0.rect.midY > $1.rect.midY }          // nearest first
        guard let lower = above.first else { return nil }
        guard let upper = above.dropFirst().first, lower.rect.midY - upper.rect.midY < 0.07 else {
            return (lower.text, "")
        }
        // The title is usually the bigger of the two.
        if lower.rect.height > upper.rect.height * 1.5 { return (lower.text, upper.text) }
        return (upper.text, lower.text)
    }

    /// Shazam and anything else: the biggest name on screen, the artist right under it.
    /// A name the artwork repeats in big letters counts for more.
    private static func largestPair(_ content: [OCRLine], all: [OCRLine]) -> (String, String)? {
        func weight(_ line: OCRLine) -> CGFloat {
            let lower = line.lower
            let repeated = lower.count >= 3 && all.contains { $0.rect != line.rect && $0.lower.contains(lower) }
            return line.rect.height * (repeated ? 1.5 : 1)
        }
        guard let title = content.max(by: { weight($0) < weight($1) }) else { return nil }
        let others = content.filter { $0.rect != title.rect }
        let below = others
            .filter { $0.rect.midY > title.rect.midY && $0.rect.midY - title.rect.midY < 0.08 }
            .min { $0.rect.midY < $1.rect.midY }
        let above = others
            .filter { $0.rect.midY < title.rect.midY && title.rect.midY - $0.rect.midY < 0.06 }
            .max { $0.rect.midY < $1.rect.midY }
        return (title.text, (below ?? above)?.text ?? "")
    }

    /// Instagram's audio line at the bottom: « artist · title ».
    private static func separatorPair(_ lines: [OCRLine]) -> (String, String)? {
        for line in lines where line.rect.midY > 0.55 {
            let parts = line.text
                .components(separatedBy: CharacterSet(charactersIn: "·•"))
                .map(clean)
                .filter { !$0.isEmpty && !noise.contains($0.lowercased()) }
            if parts.count >= 2 { return (parts[1], parts[0]) }
        }
        return nil
    }

    private static func clean(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "♫♪▶►•·-–|"))
        var words = s.split(whereSeparator: \.isWhitespace)
        // The Explicit badge, read as a lone « E » after the title.
        if words.count > 1, words.last == "E" || words.last == "🅴" { words.removeLast() }
        return words.joined(separator: " ")
    }
}

// MARK: - Reading a screenshot

enum ScreenshotReader {

    /// The screenshot's longer side, in pixels, for Vision: big enough for small text,
    /// small enough to read one in a fraction of a second.
    static let ocrSide: CGFloat = 1400

    /// The quick pass's size: plenty for the times and the app's words.
    static let quickSide: CGFloat = 800

    /// `network` lets Photos download a screenshot kept only in iCloud, which is slow.
    static func image(for asset: PHAsset, side: CGFloat, network: Bool = true,
                      timeout: TimeInterval = 20) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = network
        let once = ResumeOnce()
        return await withCheckedContinuation { continuation in
            let request = PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFit, options: options
            ) { image, _ in
                if once.claim() { continuation.resume(returning: image) }
            }
            // An iCloud download can hang for good (no network, cellular off for Photos):
            // give up on that screenshot rather than block the whole scan.
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard once.claim() else { return }
                PHImageManager.default().cancelImageRequest(request)
                continuation.resume(returning: nil)
            }
        }
    }

    /// `fast` is the quick, rough pass that sorts out screenshots with no player in a few
    /// milliseconds; `accurate` reads the few left properly.
    static func lines(in image: CGImage, fast: Bool = false) -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = fast ? .fast : .accurate
        // Artist names aren't words: correcting them makes them worse.
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["fr-FR", "en-US"]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let best = observation.topCandidates(1).first, best.confidence > 0.3 else { return nil }
            let box = observation.boundingBox           // Vision's origin is the bottom left
            return OCRLine(text: best.string,
                           rect: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
    }

    /// A small JPEG of the screenshot, kept with the entry so it can be checked later.
    static func thumbnail(of image: UIImage, width: CGFloat = 240) -> Data? {
        guard image.size.width > 0 else { return nil }
        let size = CGSize(width: width, height: image.size.height * width / image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return small.jpegData(compressionQuality: 0.7)
    }
}

/// Lets only the first of two racing callbacks resume a continuation.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

// MARK: - Is it already in the library?

/// Compares names loosely: no file exists yet for a track to download, so names are all
/// there is. Case, accents, punctuation and « (Original Mix) » don't count, and a letter or
/// two misread by the OCR still matches.
struct LibraryMatcher {
    private let tracks: [(title: String, artists: [String])]
    private let byTitle: [String: [Int]]

    init(_ library: [(title: String, artist: String)]) {
        let tracks = library.map { (title: Self.normalise($0.title), artists: Self.artistNames($0.artist)) }
        var byTitle: [String: [Int]] = [:]
        for (i, t) in tracks.enumerated() { byTitle[t.title, default: []].append(i) }
        self.tracks = tracks
        self.byTitle = byTitle
    }

    func contains(title: String, artist: String) -> Bool {
        let t = Self.normalise(title)
        guard !t.isEmpty else { return false }
        let artists = Self.artistNames(artist)
        // Without an artist only the exact title counts: too many tracks share a fuzzy one.
        if artists.isEmpty { return byTitle[t] != nil }

        if let exact = byTitle[t], exact.contains(where: { artistsMatch(artists, tracks[$0].artists) }) {
            return true
        }
        let slack = max(2, t.count / 6)
        return tracks.contains { track in
            abs(track.title.count - t.count) <= slack
                && Self.similarity(track.title, t) >= 0.85
                && artistsMatch(artists, track.artists)
        }
    }

    private func artistsMatch(_ a: [String], _ b: [String]) -> Bool {
        a.contains { x in
            b.contains { y in
                x == y
                    || (min(x.count, y.count) >= 4 && (x.contains(y) || y.contains(x)))
                    || (abs(x.count - y.count) <= 2 && Self.similarity(x, y) >= 0.85)
            }
        }
    }

    private static let versionRegex = try! NSRegularExpression(
        pattern: #"[\(\[][^\)\]]*\b(original mix|extended mix|original|extended|radio edit|feat|ft|featuring)\b[^\)\]]*[\)\]]"#)

    static func normalise(_ text: String) -> String {
        var s = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        s = versionRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        let kept = s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// « DJ ADHD, Papa Nugs & Blap feat. X » → the names one by one.
    static func artistNames(_ text: String) -> [String] {
        var s = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        for separator in [",", "&", "/", ";", " x ", " and ", " et ", " vs ", " vs. ",
                          " feat. ", " feat ", " ft. ", " ft ", " featuring "] {
            s = s.replacingOccurrences(of: separator, with: "|")
        }
        return s.split(separator: "|").map { normalise(String($0)) }.filter { !$0.isEmpty }
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty ? 1 : 0 }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1,
                                 previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return 1 - Double(previous[b.count]) / Double(max(a.count, b.count))
    }
}
