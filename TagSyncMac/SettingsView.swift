import SwiftUI

/// TagSync › Settings… (⌘,). Opens the main window first if it is closed.
struct SettingsCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Settings…") {
            if Library.shared.showSettings { Library.shared.showSettings = false; return }
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            Library.shared.showSettings = true
        }
        .keyboardShortcut(",", modifiers: .command)
    }
}

/// A sheet of the main window (so it follows it in full screen and blocks it while open):
/// menu on the left, fixed size.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    var theme = Theme.shared
    private enum Pane: String, CaseIterable, Identifiable {
        case appearance, tags, labels, challenge, usb, iphone, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .appearance: "Apparence"
            case .tags: "Tags"
            case .labels: "Labels"
            case .challenge: "Défi"
            case .usb: "Clés USB"
            case .iphone: "iPhone"
            case .about: "À propos"
            }
        }
    }

    @AppStorage("settingsPane") private var pane = Pane.appearance

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Settings").font(.headline)
                HStack {
                    TrafficLights { dismiss() }
                    Spacer()
                }
                // ⌘, again closes it (Esc too, on the red button).
                Button("") { dismiss() }
                    .keyboardShortcut(",", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            Divider()
            panes
        }
        .frame(width: 720, height: 520)     // fits the smallest window
        .background(WindowTint(color: theme.current.content, scheme: theme.current.colorScheme))
        .preferredColorScheme(theme.current.colorScheme)
        .tint(theme.current.accent)
    }

    private var panes: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(Pane.allCases) { p in
                    Button { pane = p } label: {
                        HStack(spacing: 6) {
                            Text(p.title)
                            // A newer version on GitHub: a dot on « À propos ».
                            if p == .about, Updates.shared.updateAvailable {
                                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                            }
                        }
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(pane == p ? Color.primary.opacity(0.12) : .clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(pane == p ? .isSelected : [])
                }
                Spacer()
            }
            .padding(.top, 10)
            .frame(width: 150)
            .background(Color.primary.opacity(0.04))

            Divider()

            Group {
                switch pane {
                case .appearance:
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsHeader("Thème")
                        ThemePicker()
                    }
                    .padding(20)
                case .tags:
                    TagSetupView()
                case .labels:
                    LabelsSetupView()
                        .padding(20)
                case .challenge:
                    ChallengeSetupView()
                        .padding(20)
                case .usb:
                    USBKeysSetupView()
                        .padding(20)
                case .iphone:
                    PhoneSetupView()
                        .padding(20)
                case .about:
                    AboutView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// Window buttons drawn like macOS's; only the red one does something, as in a settings window.
struct TrafficLights: View {
    var close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Circle().fill(Color(hex: 0xFF5F57))
                    .overlay {
                        if hovering {
                            Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.black.opacity(0.6))
                        }
                    }
                    .frame(width: 12, height: 12)
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .onHover { hovering = $0 }
            .help("Fermer")
            .accessibilityLabel("Fermer")
            ForEach(0..<2, id: \.self) { _ in
                Circle().fill(Color.primary.opacity(0.25)).frame(width: 12, height: 12)
            }
        }
    }
}

/// A miniature of the app per theme, like macOS's own Appearance setting.
private struct ThemePicker: View {
    var theme = Theme.shared

    var body: some View {
        HStack(spacing: 16) {
            ForEach(AppTheme.allCases) { t in
                let on = theme.current == t
                Button { theme.current = t } label: {
                    VStack(spacing: 8) {
                        ThemePreview(theme: t)
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(on ? Theme.accent : Color.primary.opacity(0.15), lineWidth: on ? 3 : 1)
                            }
                        Text(t.title).fontWeight(on ? .semibold : .regular)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Drawn with the theme's own colours (the system's dark ones for « Sombre »).
private struct ThemePreview: View {
    let theme: AppTheme
    private var ink: Color { theme == .clair ? .black : .white }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                        Circle().fill(Color(hex: $0)).frame(width: 5, height: 5)
                    }
                }
                .padding(.bottom, 3)
                line(26, 0.3)
                line(30, 0.3)
                RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.14)).frame(width: 34, height: 9)
                line(24, 0.3)
                line(28, 0.3)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: 46, alignment: .leading)
            .background(theme.sidebar ?? Color(hex: 0x2A2A2A))

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    line(40, 0.7).padding(.bottom, 2)
                    ForEach(0..<4, id: \.self) { i in
                        HStack(spacing: 5) {
                            line([44, 36, 50, 40][i], 0.4)
                            Spacer(minLength: 0)
                            line(12, 0.22)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                HStack(spacing: 5) {
                    Circle().fill(theme.accent).frame(width: 8, height: 8)
                    Capsule().fill(theme.accent).frame(width: 24, height: 3)
                    Capsule().fill(ink.opacity(0.2)).frame(height: 3)
                }
                .padding(.horizontal, 8)
                .frame(height: 16)
                .background(theme.bar ?? Color(hex: 0x303030))
            }
            .background(theme.content ?? Color(hex: 0x1E1E1E))
        }
        .frame(width: 140, height: 90)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private func line(_ width: CGFloat, _ opacity: Double) -> some View {
        Capsule().fill(ink.opacity(opacity)).frame(width: width, height: 3)
    }
}

/// Group title followed by a line.
private struct SettingsHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(.semibold)
            VStack { Divider() }
        }
    }
}

/// The user's labels: the list the label pickers offer, on the Mac and the iPhone.
private struct LabelsSetupView: View {
    var library = Library.shared
    @State private var search = ""
    @State private var newLabel = ""

    private var shown: [String] {
        search.isEmpty ? library.myLabels : library.myLabels.filter { $0.localizedCaseInsensitiveContains(search) }
    }
    /// Labels on tracks of the library that aren't in the list yet.
    private var missing: [String] {
        let mine = Set(library.myLabels.map { $0.lowercased() })
        return library.labels.filter { !mine.contains($0.lowercased()) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsHeader("Mes labels")
            Text("Les labels proposés quand tu choisis le label d'un morceau, ici et sur l'iPhone (à sa prochaine synchro). Rien n'est écrit dans Rekordbox.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Nouveau label", text: $newLabel)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Ajouter", action: add)
                    .disabled(newLabel.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer(minLength: 16)
                TextField("Rechercher", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
            }
            List {
                ForEach(shown, id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Button {
                            Task { await library.saveLabels(library.myLabels.filter { $0 != name }) }
                        } label: {
                            Image(systemName: "trash").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Retirer « \(name) » de la liste (les morceaux gardent leur label)")
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .overlay {
                if shown.isEmpty {
                    Text(search.isEmpty ? "Aucun label" : "Aucun résultat").foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("\(library.myLabels.count) label\(library.myLabels.count > 1 ? "s" : "")")
                    .foregroundStyle(.secondary)
                Spacer()
                if !missing.isEmpty {
                    Button("Ajouter les labels de ma bibliothèque (\(missing.count))") {
                        Task { await library.saveLabels(library.myLabels + missing) }
                    }
                    .help(missing.prefix(8).joined(separator: ", ") + (missing.count > 8 ? "…" : ""))
                }
            }
        }
    }

    private func add() {
        let name = newLabel.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        newLabel = ""
        Task { await library.saveLabels(library.myLabels + [name]) }
    }
}

/// What the iPhone app needs to sync with this Mac: just a code, typed once.
private struct PhoneSetupView: View {
    @State private var code = BridgeAPI.phoneCode
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsHeader("Code de synchronisation")
            if let code {
                HStack(spacing: 12) {
                    Text(code)
                        .font(.system(.title3, design: .monospaced).weight(.medium))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Button(copied ? "Copié" : "Copier") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        copied = true
                    }
                }
                Text("Dans TagSync sur l'iPhone : onglet Sync › Token. À taper une seule fois.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Pas encore de code : le pont TagSync n'est pas installé sur ce Mac.")
                    .foregroundStyle(.secondary)
            }

            SettingsHeader("Connexion")
            VStack(alignment: .leading, spacing: 6) {
                ForEach([("wifi", "L'iPhone trouve ce Mac tout seul quand ils sont sur le même Wi-Fi."),
                         ("wifi.exclamationmark", "Pas en 4G/5G, ni sur la plupart des Wi-Fi publics ou « invités »."),
                         ("lock", "Le code empêche un autre appareil du réseau de modifier ta bibliothèque.")], id: \.0) { icon, text in
                    HStack(spacing: 8) {
                        Image(systemName: icon).frame(width: 18)
                        Text(text)
                    }
                }
            }
            .foregroundStyle(.secondary)
        }
        .onAppear { code = BridgeAPI.phoneCode }
    }
}

/// Set up the four tag sections: which Rekordbox My Tag category each one uses, its name,
/// and the tags inside.
struct TagSetupView: View {
    var library = Library.shared
    private var sections = TagSections.shared
    @State private var category: TagCategory = .energy
    @State private var newTag = ""
    @State private var error: String?
    @State private var busy = false
    @State private var deleting: String?
    @State private var unlocked = false
    @State private var unlocking = false
    @State private var assigning: TagSections.Category?
    @State private var merging: TagWarnings.Warning?

    private var info: TagSections.Info? { sections.info[category] }

    private var warnings: [TagWarnings.Warning] {
        var out = TagWarnings.find(myTags: library.myTags, tracks: library.tracks,
                                   single: Set(TagCategory.allCases.filter { sections.info[$0]?.single == true }),
                                   renamed: sections.renamed)
        let n = library.conflicts.count
        if n > 0 {
            out.append(.init(text: "\(n) conflit\(n > 1 ? "s" : "") entre l'iPhone et le Mac à régler (icône de synchro)."))
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Section", selection: $category) {
                ForEach(TagCategory.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Catégorie My Tag").foregroundStyle(.secondary)
                    HStack {
                        Picker("Catégorie My Tag", selection: Binding(
                            get: { info?.rekordboxId ?? "" },
                            set: { id in
                                guard id != info?.rekordboxId else { return }
                                assigning = sections.categories.first { $0.id == id }
                            })) {
                            if info == nil { Text("À choisir…").tag("") }
                            ForEach(sections.categories) { Text($0.name).tag($0.id) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(!unlocked)
                        Button {
                            if unlocked { unlocked = false } else { unlocking = true }
                        } label: {
                            Image(systemName: unlocked ? "lock.open.fill" : "lock.fill")
                                .foregroundStyle(unlocked ? Color.orange : Color.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help(unlocked ? "Verrouiller" : "Déverrouiller pour changer la catégorie")
                    }
                }
                GridRow {
                    Text("Nom de la section").foregroundStyle(.secondary)
                    EditableField(value: info?.name ?? "") {
                        run(.init(op: "section", category: category.rawValue, to: $0))
                    }
                    .id(category)
                    .disabled(info == nil)
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Toggle("Un seul tag par morceau", isOn: Binding(
                        get: { info?.single ?? false },
                        set: { run(.init(op: "single", category: category.rawValue, on: $0)) }))
                        .disabled(info == nil)
                        .help("Choisir un tag remplace le précédent. L'iPhone suit à la prochaine synchro.")
                }
            }

            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(warnings.count) point\(warnings.count > 1 ? "s" : "") à vérifier",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline.weight(.semibold))
                    if warnings.count > 2 {
                        ScrollView { warningList }.frame(height: 96)
                    } else {
                        warningList
                    }
                }
                .padding(10)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            List {
                ForEach(library.myTags[category] ?? [], id: \.self) { name in
                    HStack {
                        EditableField(value: name) {
                            run(.init(op: "rename", category: category.rawValue, name: name, to: $0))
                        }
                        Spacer()
                        Text("\(count(name))").foregroundStyle(.secondary).monospacedDigit()
                            .help("Morceaux avec ce tag")
                        Button { deleting = name } label: { Image(systemName: "trash").foregroundStyle(Color.secondary) }
                            .buttonStyle(.borderless)
                            .help("Supprimer ce tag")
                    }
                }
            }
            .id(category)
            .overlay {
                if (library.myTags[category] ?? []).isEmpty {
                    Text("Aucun tag dans cette section").foregroundStyle(.secondary)
                }
            }

            HStack {
                TextField("Nouveau tag…", text: $newTag).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Ajouter", action: add)
                    .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .disabled(info == nil)

            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Text("Noms et tags sont écrits dans Rekordbox dès qu'il est fermé (sauvegarde faite avant). Tu peux aussi ajouter un tag depuis le panneau Infos.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .disabled(busy)
        .onChange(of: category) { newTag = ""; error = nil; unlocked = false }
        .onDisappear { unlocked = false }
        .alert("Déverrouiller la catégorie My Tag ?", isPresented: $unlocking) {
            Button("Déverrouiller") { unlocked = true }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Ce réglage relie la section « \(category.title) » à une catégorie de ton Rekordbox. Le changer remplace tous les tags affichés dans cette section. Utile seulement à la première configuration.")
        }
        .alert("Es-tu sûr de vouloir changer la catégorie ?",
               isPresented: Binding(get: { assigning != nil }, set: { if !$0 { assigning = nil } }),
               presenting: assigning) { c in
            Button("Changer", role: .destructive) {
                unlocked = false
                run(.init(op: "assign", category: category.rawValue, to: c.id))
            }
            Button("Annuler", role: .cancel) { unlocked = false }
        } message: { c in
            Text(assignMessage(c))
        }
        .task { if !library.loadedOnce { await library.refresh() } }
        .confirmationDialog("Supprimer le tag « \(deleting ?? "") » ?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { name in
            Button("Supprimer", role: .destructive) {
                run(.init(op: "delete", category: category.rawValue, name: name))
            }
            Button("Annuler", role: .cancel) {}
        } message: { name in
            let n = count(name)
            Text(n == 0 ? "Aucun morceau ne l'utilise."
                        : "\(n) morceau\(n > 1 ? "x" : "") perd\(n > 1 ? "ent" : "") ce tag dans Rekordbox à sa fermeture.")
        }
        .confirmationDialog("Quel tag garder ?",
                            isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } }),
                            presenting: merging) { w in
            ForEach(w.names, id: \.self) { name in
                let n = count(name, in: w.category)
                Button("Garder « \(name) » (\(n) morceau\(n > 1 ? "x" : ""))") { merge(w, into: name) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("Les morceaux qui ont l'autre tag reçoivent celui que tu gardes, dans Rekordbox à sa fermeture. La fusion ne s'annule pas.")
        }
    }

    private var warningList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(warnings) { w in
                HStack {
                    Text(w.text).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if w.names.count > 1 {
                        Button("Fusionner…") { merging = w }.controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func count(_ name: String, in cat: TagCategory? = nil) -> Int {
        library.tracks.reduce(0) { $0 + ($1.tags(cat ?? category).contains(name) ? 1 : 0) }
    }

    /// Every other tag of the warning becomes `kept` on its tracks.
    private func merge(_ w: TagWarnings.Warning, into kept: String) {
        guard let cat = w.category else { return }
        busy = true
        Task {
            error = nil
            for name in w.names where name != kept && error == nil {
                error = await library.changeTags(.init(op: "merge", category: cat.rawValue, name: name, to: kept))
            }
            busy = false
        }
    }

    private func assignMessage(_ c: TagSections.Category) -> String {
        var lines: [String] = []
        if let old = info {
            let n = library.tracks.filter { !$0.tags(category).isEmpty }.count
            lines.append("La section « \(category.title) » n'affichera plus les tags de « \(old.name) » (\(n) morceau\(n > 1 ? "x" : "")), mais ceux de « \(c.name) ».")
        } else {
            lines.append("La section « \(category.title) » affichera les tags de « \(c.name) ».")
        }
        if let other = TagCategory.allCases.first(where: { $0 != category && sections.info[$0]?.rekordboxId == c.id }) {
            lines.append(info == nil ? "La section « \(other.title) » n'aura plus de catégorie."
                                     : "Les deux sections s'échangent : « \(other.title) » prendra « \(info!.name) ».")
        }
        lines.append("Aucun tag n'est supprimé dans Rekordbox.")
        return lines.joined(separator: "\n\n")
    }

    private func add() {
        let n = newTag.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        run(.init(op: "add", category: category.rawValue, name: n)) { newTag = "" }
    }

    private func run(_ op: BridgeAPI.TagOp, done: @escaping () -> Void = {}) {
        busy = true
        Task {
            error = await library.changeTags(op)
            if error == nil { done() }
            busy = false
        }
    }
}

/// A text field that commits on Return or when it loses focus, and goes back to the current
/// value if it is left empty or refused.
private struct EditableField: View {
    let value: String
    var onCommit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 260)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, v in text = v }
            .onSubmit { focused = false }
            .onChange(of: focused) { _, f in
                guard !f else { return }
                let v = text.trimmingCharacters(in: .whitespaces)
                text = value
                if !v.isEmpty, v != value { onCommit(v) }
            }
    }
}

/// Settings › Clés USB: the keys TagSync compares with Rekordbox, and the ones it leaves alone.
struct USBKeysSetupView: View {
    var usb = USBKeys.shared
    private let fr = Locale(identifier: "fr_FR")

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsHeader("Clés suivies")
                Text("TagSync compare ces clés à Rekordbox (symbole de clé dans la barre latérale). Il ne les modifie jamais.")
                    .font(.callout).foregroundStyle(.secondary)
                if usb.keys.isEmpty {
                    Text("Aucune. Branche une clé exportée depuis Rekordbox.")
                        .foregroundStyle(.secondary)
                }
                ForEach(usb.keys) { key in
                    HStack {
                        Image(systemName: key.connected ? "externaldrive.fill" : "externaldrive")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(key.name).fontWeight(.medium)
                            Text(key.connected ? "Branchée · \(key.playlists.count) playlists"
                                 : "Débranchée · vue le \(key.lastSeen.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(fr)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Ignorer") { usb.ignore(key) }
                            .help("Pour une clé de secours : TagSync ne la lira plus, même branchée")
                    }
                    .padding(.vertical, 2)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsHeader("Clés ignorées")
                Text("Une clé de secours, par exemple : TagSync ne la lit pas, même branchée.")
                    .font(.callout).foregroundStyle(.secondary)
                if usb.ignored.isEmpty {
                    Text("Aucune.").foregroundStyle(.secondary)
                }
                ForEach(usb.ignored) { key in
                    HStack {
                        Image(systemName: "externaldrive.badge.xmark").foregroundStyle(.secondary)
                        Text(key.name)
                        Spacer()
                        Button("Suivre de nouveau") { usb.unignore(key) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}
