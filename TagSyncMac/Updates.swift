import AppKit
import Observation
import SwiftUI

/// Is there a newer TagSync on GitHub? Checked at launch (at most twice a day) and from
/// Réglages › À propos. TagSync isn't signed with a paid Apple account, so it can't update
/// itself: it offers the DMG and the steps instead.
@MainActor
@Observable
final class Updates {
    static let shared = Updates()

    struct Release: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let published_at: String?
        let assets: [Asset]
        struct Asset: Decodable { let name: String; let browser_download_url: String }

        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
        var dmg: URL? {
            (assets.first { $0.name.lowercased().hasSuffix(".dmg") }?.browser_download_url).flatMap(URL.init(string:))
        }
        var date: Date? { published_at.flatMap { ISO8601DateFormatter().date(from: $0) } }
    }

    enum State: Equatable {
        case idle, checking, upToDate, available, failed(String)
    }

    private(set) var state: State = .idle
    private(set) var latest: Release?

    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    private static let api = URL(string: "https://api.github.com/repos/guillaume-requena/TagSync/releases/latest")!

    var updateAvailable: Bool { state == .available }

    /// At launch: not more than every 12 hours.
    func checkIfDue() async {
        let last = UserDefaults.standard.double(forKey: "updatesLastCheck")
        guard Date.now.timeIntervalSince1970 - last > 12 * 3600 || latest == nil else { return }
        await check()
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        var req = URLRequest(url: Self.api)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 15
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed("GitHub ne répond pas pour l'instant.")
                return
            }
            let r = try JSONDecoder().decode(Release.self, from: data)
            latest = r
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "updatesLastCheck")
            state = Self.isNewer(r.version, than: Self.current) ? .available : .upToDate
        } catch {
            state = .failed("Vérification impossible (pas de connexion ?).")
        }
    }

    /// "1.10" > "1.9" > "1.2.1" > "1.2".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }
}

/// Réglages › À propos: the version, and how to install a newer one.
struct AboutView: View {
    var updates = Updates.shared
    @State private var copied = false
    private let fr = Locale(identifier: "fr_FR")

    /// Where this copy is installed (the command must name it).
    private var command: String {
        "xattr -dr com.apple.quarantine \"\(Bundle.main.bundlePath)\""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("TagSync").font(.title2.weight(.bold))
                        Text("Version \(Updates.current)\(Updates.build.isEmpty ? "" : " (\(Updates.build))")")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await updates.check() }
                    } label: {
                        if updates.state == .checking {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Vérifier les mises à jour")
                        }
                    }
                }

                status

                if updates.updateAvailable, let r = updates.latest {
                    steps(r)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await updates.checkIfDue() }
    }

    @ViewBuilder
    private var status: some View {
        switch updates.state {
        case .idle, .checking:
            EmptyView()
        case .upToDate:
            Label("TagSync est à jour.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
        case .available:
            if let r = updates.latest {
                VStack(alignment: .leading, spacing: 8) {
                    Label("TagSync \(r.version) est disponible", systemImage: "arrow.down.circle.fill")
                        .font(.headline).foregroundStyle(Theme.accent)
                    if let d = r.date {
                        Text("Publiée le \(d.formatted(.dateTime.day().month(.wide).year().locale(fr))).")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let notes = r.body, !notes.isEmpty,
                       let text = try? AttributedString(markdown: notes,
                                                        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                        Text(text)
                            .font(.callout)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private func steps(_ r: Updates.Release) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Installer la mise à jour").fontWeight(.semibold)
            Text("Tes données (réglages, sauvegardes Rekordbox, iPhone relié, Défi) sont gardées : elles ne sont pas dans l'app.")
                .font(.callout).foregroundStyle(.secondary)
            step(1, "Télécharge la nouvelle version.") {
                Button {
                    NSWorkspace.shared.open(r.dmg ?? URL(string: r.html_url)!)
                } label: {
                    Label("Télécharger TagSync \(r.version)", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
            }
            step(2, "Quitte TagSync (⌘Q).") { EmptyView() }
            step(3, "Ouvre le DMG et glisse TagSync sur Applications, puis choisis « Remplacer ».") { EmptyView() }
            step(4, "Ouvre Terminal, colle cette commande et appuie sur Entrée (macOS bloque chaque nouvelle copie téléchargée).") {
                HStack(spacing: 8) {
                    Text(command)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    Button(copied ? "Copiée" : "Copier") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copied = true
                    }
                    .controlSize(.small)
                }
            }
            step(5, "Rouvre TagSync.") { EmptyView() }
        }
    }

    private func step<Extra: View>(_ n: Int, _ text: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.callout.monospacedDigit().bold())
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                extra()
            }
        }
    }
}
