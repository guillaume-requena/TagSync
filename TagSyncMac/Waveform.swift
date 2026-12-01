import AVFoundation
import SwiftUI

/// Overview waveform of an audio file: one (peak, rms) pair per slice, 0…1, computed once and cached.
struct WaveformData: Sendable {
    var peaks: [Float]
    var rms: [Float]
}

enum Waveform {
    static let slices = 600
    @MainActor private static var cache: [String: WaveformData] = [:]
    @MainActor private static var order: [String] = []

    @MainActor
    static func data(for track: Track) async -> WaveformData? {
        if let hit = cache[track.id] { return hit }
        guard let url = track.fileURL else { return nil }
        let asset = AVURLAsset(url: url)
        guard let audio = try? await asset.loadTracks(withMediaType: .audio).first,
              let duration = try? await asset.load(.duration).seconds, duration > 0 else { return nil }
        let result = await Task.detached(priority: .userInitiated) { compute(asset, audio, duration) }.value
        guard let result else { return nil }
        cache[track.id] = result
        order.append(track.id)
        if order.count > 200 { cache[order.removeFirst()] = nil }
        return result
    }

    /// Decodes the file to low-rate mono PCM and keeps the loudest sample / RMS of each slice.
    private nonisolated static func compute(_ asset: AVURLAsset, _ audioTrack: AVAssetTrack,
                                            _ duration: Double) -> WaveformData? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }

        let rate = 8000.0
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        let total = max(Int(duration * rate), slices)
        let perSlice = Double(total) / Double(slices)
        var peaks = [Float](repeating: 0, count: slices)
        var sums = [Double](repeating: 0, count: slices)
        var counts = [Int](repeating: 0, count: slices)
        var index = 0

        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                              totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
                  let pointer else { continue }
            let n = length / 2
            pointer.withMemoryRebound(to: Int16.self, capacity: n) { samples in
                for i in 0..<n {
                    let slice = min(Int(Double(index) / perSlice), slices - 1)
                    let v = Float(abs(Int32(samples[i]))) / 32768
                    if v > peaks[slice] { peaks[slice] = v }
                    sums[slice] += Double(v * v)
                    counts[slice] += 1
                    index += 1
                }
            }
        }
        guard reader.status == .completed || index > 0 else { return nil }

        var rms = (0..<slices).map { counts[$0] > 0 ? Float((sums[$0] / Double(counts[$0])).squareRoot()) : 0 }
        // Normalise so quiet masters still fill the bar.
        let maxPeak = max(peaks.max() ?? 1, 0.01), maxRms = max(rms.max() ?? 1, 0.01)
        peaks = peaks.map { $0 / maxPeak }
        rms = rms.map { min($0 / maxRms, 1) }
        return WaveformData(peaks: peaks, rms: rms)
    }
}

/// A phrase of the track, from Rekordbox's analysis.
struct TrackSection: Decodable, Hashable, Sendable {
    let start: Double
    let end: Double
    let role: String      // intro, build, drop, break, groove, outro
    let label: String

    var color: Color {
        switch role {
        case "intro", "outro": Color(red: 0.55, green: 0.6, blue: 0.7)
        case "build": Color(red: 1.0, green: 0.72, blue: 0.2)
        case "drop": Color(red: 1.0, green: 0.33, blue: 0.4)
        case "break": Color(red: 0.35, green: 0.6, blue: 1.0)
        default: Color(red: 0.3, green: 0.8, blue: 0.7)      // groove
        }
    }
}

enum Sections {
    @MainActor private static var cache: [String: [TrackSection]] = [:]

    @MainActor
    static func of(_ track: Track) async -> [TrackSection] {
        if let hit = cache[track.id] { return hit }
        guard let s = try? await BridgeAPI.sections(for: track.id) else { return [] }
        cache[track.id] = s
        return s
    }
}

/// Seek bar drawn as the track's waveform: played part in the accent colour, click or drag to seek.
struct WaveformBar: View {
    let track: Track?
    let progress: Double
    var onSeek: (Double) -> Void
    @State private var data: WaveformData?
    @State private var sections: [TrackSection] = []
    @State private var scrub: Double?
    @State private var hover: Double?

    var body: some View {
        GeometryReader { geo in
            let shown = scrub ?? progress
            let length = player.duration
            Canvas { ctx, size in
                drawBands(ctx, size: size, length: length)
                draw(ctx, size: CGSize(width: size.width, height: size.height - stripHeight), played: shown)
                drawStrip(ctx, size: size, length: length, played: shown)
            }
            .overlay(alignment: .leading) {
                if let h = hover, scrub == nil {
                    Rectangle().fill(Color.primary.opacity(0.5))
                        .frame(width: 1)
                        .offset(x: h * geo.size.width)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in scrub = fraction(v.location.x, geo.size.width) }
                .onEnded { v in
                    onSeek(fraction(v.location.x, geo.size.width))
                    scrub = nil
                })
            .onContinuousHover { phase in
                if case .active(let p) = phase { hover = fraction(p.x, geo.size.width) } else { hover = nil }
            }
            .help(hoverHelp(length: length))
        }
        .task(id: track?.id) {
            data = nil
            sections = []
            guard let track else { return }
            async let s = Sections.of(track)
            data = await Waveform.data(for: track)
            sections = await s
        }
        .animation(.easeOut(duration: 0.25), value: data == nil)
    }

    private var player: Player { Player.shared }
    private var stripHeight: CGFloat { sections.isEmpty ? 0 : 12 }

    private func hoverHelp(length: Double) -> String {
        guard let h = hover, length > 0,
              let s = sections.first(where: { h * length >= $0.start && h * length < $0.end }) else { return "" }
        return "\(s.label) · \(Track.format(seconds: s.start)) – \(Track.format(seconds: s.end))"
    }

    /// Faint coloured background behind the waveform for each phrase.
    private func drawBands(_ ctx: GraphicsContext, size: CGSize, length: Double) {
        guard length > 0 else { return }
        for s in sections {
            let x0 = size.width * s.start / length, x1 = size.width * min(s.end, length) / length
            ctx.fill(Path(CGRect(x: x0, y: 0, width: max(x1 - x0, 0), height: size.height - stripHeight)),
                     with: .color(s.color.opacity(0.10)))
        }
    }

    /// Coloured strip under the waveform, with the phrase names where they fit.
    private func drawStrip(_ ctx: GraphicsContext, size: CGSize, length: Double, played: Double) {
        guard length > 0, !sections.isEmpty else { return }
        let y = size.height - stripHeight + 2, h = stripHeight - 2
        for s in sections {
            let x0 = size.width * s.start / length, x1 = size.width * min(s.end, length) / length
            let rect = CGRect(x: x0 + 0.5, y: y, width: max(x1 - x0 - 1, 0), height: h)
            let past = s.end / length <= played
            ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(s.color.opacity(past ? 0.45 : 0.85)))
            let text = ctx.resolve(Text(s.label).font(.system(size: 8, weight: .bold)).foregroundStyle(.black.opacity(0.75)))
            let tsize = text.measure(in: CGSize(width: 200, height: h))
            if tsize.width + 4 <= rect.width {
                ctx.draw(text, at: CGPoint(x: rect.minX + 3, y: rect.midY), anchor: .leading)
            }
        }
    }

    private func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        width > 0 ? Double(min(max(x / width, 0), 1)) : 0
    }

    private func draw(_ ctx: GraphicsContext, size: CGSize, played: Double) {
        let mid = size.height / 2
        let playedX = size.width * played
        guard let data, !data.peaks.isEmpty else {
            // Not loaded (yet): a plain line.
            ctx.fill(Path(CGRect(x: 0, y: mid - 1, width: size.width, height: 2)), with: .color(.secondary.opacity(0.3)))
            ctx.fill(Path(CGRect(x: 0, y: mid - 1, width: playedX, height: 2)), with: .color(.accentColor))
            return
        }
        let step: CGFloat = 3, barWidth: CGFloat = 2
        let bars = max(Int(size.width / step), 1)
        var playedPeak = Path(), restPeak = Path(), playedBody = Path(), restBody = Path()
        for b in 0..<bars {
            // Loudest slice that falls under this bar.
            let lo = b * data.peaks.count / bars, hi = max((b + 1) * data.peaks.count / bars, lo + 1)
            let peak = CGFloat(data.peaks[lo..<min(hi, data.peaks.count)].max() ?? 0)
            let body = CGFloat(data.rms[lo..<min(hi, data.rms.count)].max() ?? 0)
            let x = CGFloat(b) * step
            let ph = max(peak * mid, 0.5), bh = max(body * mid, 0.5)
            let peakRect = CGRect(x: x, y: mid - ph, width: barWidth, height: ph * 2)
            let bodyRect = CGRect(x: x, y: mid - bh, width: barWidth, height: bh * 2)
            if x + barWidth / 2 <= playedX {
                playedPeak.addRect(peakRect); playedBody.addRect(bodyRect)
            } else {
                restPeak.addRect(peakRect); restBody.addRect(bodyRect)
            }
        }
        ctx.fill(restPeak, with: .color(.secondary.opacity(0.25)))
        ctx.fill(restBody, with: .color(.secondary.opacity(0.55)))
        ctx.fill(playedPeak, with: .color(.accentColor.opacity(0.45)))
        ctx.fill(playedBody, with: .color(.accentColor))
    }
}
