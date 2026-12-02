import SwiftUI

/// TagSync › Réglages… (⌘,)
struct SettingsView: View {
    var body: some View {
        TabView {
            Form { ThemeMenu().pickerStyle(.inline) }
                .padding(20)
                .frame(width: 320)
                .tabItem { Label("Apparence", systemImage: "paintbrush") }
            TagSetupView()
                .frame(width: 560, height: 600)
                .tabItem { Label("Tags", systemImage: "tag") }
        }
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
                    Picker("Catégorie My Tag", selection: Binding(
                        get: { info?.rekordboxId ?? "" },
                        set: { id in if !id.isEmpty, id != info?.rekordboxId {
                            run(.init(op: "assign", category: category.rawValue, to: id)) } })) {
                        if info == nil { Text("À choisir…").tag("") }
                        ForEach(sections.categories) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("La catégorie My Tag de ton Rekordbox affichée dans cette section. Si une autre section l'utilise déjà, les deux s'échangent.")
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
                    ScrollView {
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
                    .frame(height: min(CGFloat(warnings.count) * 32, 96))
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
                        Button { deleting = name } label: { Image(systemName: "trash") }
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
        .onChange(of: category) { newTag = ""; error = nil }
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
