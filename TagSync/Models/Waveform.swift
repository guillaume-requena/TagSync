import AVFoundation
import SwiftUI

/// One slice of a waveform: its loudness (0…1) and its share of bass (0…1).
struct WaveBar: Equatable {
    let level: Float
    let bass: Float
}

/// Works a waveform out on the phone, from the track's own audio file. MediaPlayer gives the
/// file's address for tracks synced from the Mac, so this needs neither the Mac nor Rekordbox.
/// Tracks with no readable file (Apple Music downloads, protected files) get none.
enum WaveformReader {
    /// The track in `bars` slices: loudness (0…1) and how much of it is bass. Read at 8 kHz mono
    /// (the lowest rate the reader accepts; below it throws): plenty for a picture, and quick.
    static func read(url: URL, bars: Int) async -> [WaveBar] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 8000,
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        // Each sample, and its bass part: a one-pole low-pass at about 150 Hz.
        var samples: [Float] = []
        var basses: [Float] = []
        var low: Float = 0
        let alpha: Float = 1 - exp(-2 * .pi * 150 / 8000)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Int16](repeating: 0, count: length / 2)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk)
            for value in chunk {
                let x = Float(value)
                low += alpha * (x - low)
                samples.append(x)
                basses.append(low)
            }
        }
        guard samples.count >= bars else { return [] }

        // Root mean square per slice, then scaled to the loudest one. The bass share colours the
        // bar: drops and grooves (bass) apart from breakdowns and intros (no kick, no bass line).
        let size = samples.count / bars
        func rms(_ a: ArraySlice<Float>) -> Float { (a.reduce(0) { $0 + $1 * $1 } / Float(a.count)).squareRoot() }
        let raw = (0..<bars).map { i -> (Float, Float) in
            let range = (i * size)..<((i + 1) * size)
            let all = rms(samples[range])
            return (all, all > 0 ? min(rms(basses[range]) / all, 1) : 0)
        }
        let top = raw.map(\.0).max() ?? 0
        guard top > 0 else { return [] }
        let topBass = max(raw.map(\.1).max() ?? 1, 0.01)
        return raw.map { WaveBar(level: max($0.0 / top, 0.04), bass: $0.1 / topBass) }
    }
}

/// The full-screen player's waveforms, kept for the tracks played lately. The player asks for
/// the track playing and the one after it, so the next one is usually ready before Next.
final class WaveformCache: ObservableObject {
    static let shared = WaveformCache()
    /// Thinner than the Défi's: the player is wider.
    static let bars = 110
    /// A few minutes of listening, back and forth. About 1 kB each.
    private static let kept = 40

    @Published private(set) var waveforms: [String: [WaveBar]] = [:]
    /// Most recent last, to know which to forget first.
    private var order: [String] = []
    /// Being read now, so asking twice doesn't read the file twice.
    private var reading: Set<String> = []
    /// Tracks whose file can't be read: not tried again at every look.
    private var unreadable: Set<String> = []

    private init() {}

    func bars(for id: String) -> [WaveBar] { waveforms[id] ?? [] }

    /// Starts reading `track`'s waveform unless it is known already. `soon` is for the track
    /// on screen; the next one waits behind it.
    func load(_ track: Track, soon: Bool = true) {
        let id = track.id
        if waveforms[id] != nil {
            order.removeAll { $0 == id }
            order.append(id)
            return
        }
        guard !reading.contains(id), !unreadable.contains(id) else { return }
        guard let url = MusicLibrary.shared.mediaItem(for: track)?.assetURL else {
            unreadable.insert(id)
            return
        }
        reading.insert(id)
        Task.detached(priority: soon ? .userInitiated : .utility) { [weak self] in
            let bars = await WaveformReader.read(url: url, bars: Self.bars)
            await MainActor.run { self?.store(bars, for: id) }
        }
    }

    private func store(_ bars: [WaveBar], for id: String) {
        reading.remove(id)
        guard !bars.isEmpty else { unreadable.insert(id); return }
        waveforms[id] = bars
        order.append(id)
        while order.count > Self.kept { waveforms[order.removeFirst()] = nil }
    }
}

/// Bars like a SoundCloud waveform, coloured by section: blue where the bass carries the
/// track (drops, grooves), warm where it drops out (intros, breakdowns). Played bars are bright,
/// the rest dimmed, with a line at the playing position. Small flat bars until it's worked out.
struct WaveformBars: View {
    let levels: [WaveBar]
    let fraction: Double
    /// How many flat bars stand in while it is worked out (or when the file can't be read).
    var placeholderCount = 80

    var body: some View {
        Canvas { context, size in
            let count = levels.isEmpty ? placeholderCount : levels.count
            let step = size.width / CGFloat(count)
            let barWidth = max(step * 0.62, 1)
            let played = size.width * CGFloat(fraction)
            for i in 0..<count {
                let bar = levels.isEmpty ? nil : levels[i]
                let height = max(size.height * CGFloat(bar?.level ?? 0.08), 2)
                let x = CGFloat(i) * step + (step - barWidth) / 2
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                let isPlayed = x + barWidth / 2 <= played
                let color = bar.map { Self.color(bass: $0.bass) } ?? Color(.systemGray3)
                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                             with: .color(color.opacity(isPlayed ? 1 : 0.38)))
            }
            let line = CGRect(x: min(max(played - 1, 0), size.width - 2), y: 0, width: 2, height: size.height)
            context.fill(Path(roundedRect: line, cornerRadius: 1), with: .color(.primary))
        }
    }

    /// From warm orange (no bass) to deep blue (all bass).
    private static func color(bass: Float) -> Color {
        let t = Double(min(max(bass, 0), 1))
        return Color(hue: 0.08 + (0.62 - 0.08) * t, saturation: 0.75, brightness: 0.95 - 0.1 * t)
    }
}
