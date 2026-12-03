import Foundation

/// Installs the bridge that TagSync.app carries (Contents/Resources/bridge + python), so a Mac
/// needs nothing else: no Python, pip or Terminal.
///
/// Same setup as install_bridge.sh: a LaunchAgent that listens on port 8765, advertises the Mac
/// on Bonjour for the iPhone, and starts the bridge on the first connection; the bridge quits
/// after 10 minutes without activity. Only the program changes: the Python inside this app.
/// Rewritten when the app was moved or updated; otherwise left alone.
enum BridgeInstaller {
    static let label = "com.tagsync.bridge"

    enum Problem: LocalizedError {
        case noRekordbox
        case notInApplications
        case launchctl(String)

        var errorDescription: String? {
            switch self {
            case .noRekordbox:
                return "Rekordbox introuvable sur ce Mac. Installe Rekordbox 6 ou 7 et ouvre-le une fois pour créer ta bibliothèque, puis clique sur Réessayer."
            case .notInApplications:
                return "Glisse TagSync dans ton dossier Applications, puis ouvre-le depuis là (pas depuis le DMG ni Téléchargements)."
            case .launchctl(let msg):
                return "Le pont TagSync n'a pas pu démarrer (\(msg))."
            }
        }
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    static let supportDir = home.appendingPathComponent("Library/Application Support/TagSync")
    static let dataDir = supportDir.appendingPathComponent("data")
    static let logFile = home.appendingPathComponent("Library/Logs/TagSync/bridge.log")
    private static let plistURL = home.appendingPathComponent("Library/LaunchAgents/\(label).plist")

    static var rekordboxFound: Bool {
        // Rekordbox 6 and 7 keep their library here.
        FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/Pioneer/rekordbox/master.db").path)
    }

    private static var task: Task<Void, Error>?

    /// Once per launch (a retry after a failure runs it again).
    static func prepare() async throws {
        if let task { return try await task.value }
        let t = Task.detached(priority: .userInitiated) { try install() }
        task = t
        do { try await t.value } catch { task = nil; throw error }
    }

    /// Opened straight from the DMG or from Downloads: macOS runs a temporary read-only copy
    /// ("App Translocation") that disappears, so the bridge can't point at it.
    static var runsFromTemporaryCopy: Bool {
        let path = Bundle.main.bundlePath
        return path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/")
    }

    private static func install() throws {
        guard rekordboxFound else { throw Problem.noRekordbox }
        guard let res = Bundle.main.resourceURL else { return }
        let python = res.appendingPathComponent("python/bin/python3")
        let script = res.appendingPathComponent("bridge/tagsync_bridge.py")
        let fm = FileManager.default
        // A build without the embedded Python (scripts/build_embedded_python.sh not run):
        // keep whatever install_bridge.sh set up.
        guard fm.isExecutableFile(atPath: python.path), fm.fileExists(atPath: script.path) else { return }
        guard !runsFromTemporaryCopy else { throw Problem.notInApplications }
        // Downloaded app: the bridge's Python is started by launchd, not by the user, so macOS
        // would block it as an unknown download. The user already allowed the app itself.
        for dir in ["python", "bridge"] {
            _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", res.appendingPathComponent(dir).path])
        }

        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [python.path, "-u", "-s", script.path,
                                 "--launchd", "--idle-exit", "10", "--data-dir", dataDir.path],
            "WorkingDirectory": supportDir.path,
            "EnvironmentVariables": [
                // Python's compiled files go here, not inside the app (that would break its signature).
                "PYTHONPYCACHEPREFIX": home.appendingPathComponent("Library/Caches/TagSync/pycache").path,
                "PYTHONNOUSERSITE": "1",
                // Changes with the bridge's code, so an updated app restarts the bridge.
                "TAGSYNC_BRIDGE_VERSION": bridgeVersion(script),
            ],
            "Sockets": ["Listener": ["SockServiceName": "8765", "SockFamily": "IPv4", "Bonjour": "tagsync"]],
            // Stopped while writing to Rekordbox: the bridge finishes the write first.
            "ExitTimeOut": 60,
            "StandardOutPath": logFile.path,
            "StandardErrorPath": logFile.path,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let domain = "gui/\(getuid())"
        let loaded = launchctl(["print", "\(domain)/\(label)"]).status == 0
        if loaded, (try? Data(contentsOf: plistURL)) == data { return }   // already this app's bridge

        try data.write(to: plistURL, options: .atomic)
        if loaded {
            _ = launchctl(["bootout", "\(domain)/\(label)"])
            // bootout returns before the old bridge has exited; bootstrap would fail meanwhile.
            for _ in 0..<120 where launchctl(["print", "\(domain)/\(label)"]).status == 0 {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        let boot = launchctl(["bootstrap", domain, plistURL.path])
        if boot.status != 0 { throw Problem.launchctl(boot.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static func bridgeVersion(_ script: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: script.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let date = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)-\(Int(date))"
    }

    private static func launchctl(_ args: [String]) -> (status: Int32, output: String) {
        run("/bin/launchctl", args)
    }

    private static func run(_ tool: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }
}
