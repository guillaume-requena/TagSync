import SwiftUI

/// The app's look: « Clair », « Gris » or « Sombre » (the original, system dark look).
/// Each one has its own background tones and accent colour so TagSync doesn't look like every other app.
enum AppTheme: String, CaseIterable, Identifiable {
    case clair, gris, sombre
    var id: String { rawValue }

    var title: String {
        switch self {
        case .clair: "Clair"
        case .gris: "Gris"
        case .sombre: "Sombre"
        }
    }

    var colorScheme: ColorScheme { self == .clair ? .light : .dark }

    /// Main area (list, graph, toolbar). nil: the system's own background.
    var content: Color? {
        switch self {
        case .clair: Color(hex: 0xF6F7F9)      // cool white
        case .gris: Color(hex: 0x3A3C41)       // slate grey
        case .sombre: nil
        }
    }
    var sidebar: Color? {
        switch self {
        case .clair: Color(hex: 0xECEEF1)
        case .gris: Color(hex: 0x313338)
        case .sombre: nil
        }
    }
    /// Right panel (Infos, BPM + clé, À suivre).
    var panel: Color? {
        switch self {
        case .clair: Color(hex: 0xF0F2F5)
        case .gris: Color(hex: 0x35373C)
        case .sombre: nil
        }
    }
    /// Player bar and list footer.
    var bar: Color? {
        switch self {
        case .clair: Color(hex: 0xE6E9ED)
        case .gris: Color(hex: 0x2C2E32)
        case .sombre: nil
        }
    }
    var accent: Color {
        switch self {
        case .gris: Color(hex: 0x3FBFA0)       // mint
        case .clair, .sombre: .accentColor
        }
    }
}

/// Current theme, readable from anywhere (views redraw when it changes).
@Observable final class Theme {
    static let shared = Theme()
    var current: AppTheme {
        didSet { UserDefaults.standard.set(current.rawValue, forKey: "appTheme") }
    }
    private init() {
        current = AppTheme(rawValue: UserDefaults.standard.string(forKey: "appTheme") ?? "") ?? .sombre
    }

    /// Use instead of Color.accentColor so the accent follows the theme.
    static var accent: Color { shared.current.accent }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    /// Paints a theme background behind a view (and its scroll content, for lists and tables).
    /// With no colour (Sombre), the system look stays untouched.
    func themeBackground(_ color: Color?) -> some View {
        self
            .scrollContentBackground(color == nil ? .automatic : .hidden)
            .background { if let color { color.ignoresSafeArea() } }
    }

    /// Bars: the theme's bar colour, or the system's bar material.
    func themeBar(_ color: Color?) -> some View {
        background { if let color { color } else { Rectangle().fill(.bar) } }
    }
}

/// « Présentation › Apparence » menu.
struct ThemeMenu: View {
    @Bindable var theme = Theme.shared
    var body: some View {
        Picker("Apparence", selection: $theme.current) {
            ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
        }
    }
}

/// Paints the window itself (under the toolbar and title bar) in the theme colour.
/// Also sets the window's appearance: AppKit controls SwiftUI hosts (the filter menus) follow the
/// window, not preferredColorScheme, and stayed white-on-light in « Clair » when macOS is dark.
struct WindowTint: NSViewRepresentable {
    var color: Color?
    var scheme: ColorScheme
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        let c = color
        let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        DispatchQueue.main.async {
            v.window?.appearance = appearance
            v.window?.backgroundColor = c.map { NSColor($0) } ?? .windowBackgroundColor
        }
    }
}
