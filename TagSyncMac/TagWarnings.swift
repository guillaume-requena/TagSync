import Foundation

/// Things worth checking in the tag setup (Réglages › Tags). Nothing is changed by itself.
enum TagWarnings {
    struct Renamed: Decodable, Equatable { let category: String; let from: String; let to: String }

    struct Warning: Identifiable {
        let text: String
        /// Tags of one section that can be merged (suggested one first); empty if not a duplicate.
        var category: TagCategory? = nil
        var names: [String] = []
        var id: String { text }
    }

    static func find(myTags: [TagCategory: [String]], tracks: [Track], single: Set<TagCategory>,
                     renamed: [Renamed]) -> [Warning] {
        var out: [Warning] = []
        for cat in TagCategory.allCases {
            let names = myTags[cat] ?? []

            // A name that came back after being renamed (a phone that hadn't synced yet).
            var explained = Set<String>()
            for r in renamed where r.category == cat.rawValue {
                guard let old = names.first(where: { $0.lowercased() == r.from.lowercased() }),
                      let new = names.first(where: { $0.lowercased() == r.to.lowercased() }) else { continue }
                explained.insert(old)
                let n = tracks.filter { $0.tags(cat).contains(old) }.count
                out.append(.init(text: "\(cat.title) : « \(old) » avait été fusionné ou renommé en « \(new) » et est réapparu (\(count(n))).",
                                 category: cat, names: [new, old]))
            }

            // Spelling variants in one section.
            for group in Dictionary(grouping: names, by: key).values where group.count > 1 {
                if group.contains(where: explained.contains) { continue }
                let used = { (name: String) in tracks.filter { $0.tags(cat).contains(name) }.count }
                let sorted = group.sorted { (used($0), $1) > (used($1), $0) }
                let list = sorted.map { "« \($0) »" }.joined(separator: ", ")
                out.append(.init(text: "\(cat.title) : doublon probable, \(list).", category: cat, names: sorted))
            }

            // Several tags where only one is allowed.
            if single.contains(cat) {
                let many = tracks.filter { $0.tags(cat).count > 1 }
                if !many.isEmpty {
                    let titles = many.prefix(3).map(\.title).joined(separator: ", ") + (many.count > 3 ? "…" : "")
                    out.append(.init(text: "\(cat.title) : \(count(many.count)) avec plusieurs tags au lieu d'un seul (\(titles))."))
                }
            }
        }

        // The same name in several sections.
        var places: [String: [(TagCategory, String)]] = [:]
        for cat in TagCategory.allCases { for n in myTags[cat] ?? [] { places[key(n), default: []].append((cat, n)) } }
        for (_, found) in places.sorted(by: { $0.key < $1.key }) {
            let cats = TagCategory.allCases.filter { c in found.contains { $0.0 == c } }
            if cats.count > 1 {
                out.append(.init(text: "« \(found[0].1) » existe dans plusieurs sections : \(cats.map(\.title).joined(separator: ", "))."))
            }
        }
        return out
    }

    private static func count(_ n: Int) -> String { "\(n) morceau\(n > 1 ? "x" : "")" }

    /// Case, accents, spaces, punctuation and a final « s » don't make a different tag.
    private static func key(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let k = String(folded.filter { $0.isLetter || $0.isNumber })
        guard !k.isEmpty else { return name }
        return k.count > 3 && k.hasSuffix("s") ? String(k.dropLast()) : k
    }
}
