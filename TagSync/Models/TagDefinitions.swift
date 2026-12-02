import Foundation

struct TagCategory: Identifiable {
    let id: String
    let name: String
    /// One tag per track in this section (set in the Mac app).
    var single = false
    var tags: [String]
}

/// The tag sections and the tags to choose from. They come from Rekordbox (My Tag) through the
/// bridge and are cached for offline use; the phone only adds the tags created here that
/// Rekordbox doesn't have yet. Tags already put on tracks live in TagStore, not here.
class TagDefinitions: ObservableObject {
    static let shared = TagDefinitions()

    /// Section ids, in display order, with Rekordbox's default names (before the first sync).
    private static let sections = [("energy", "Energy"), ("style", "Style"),
                                   ("components", "Components"), ("situation", "Situation")]

    /// What Rekordbox had at the last sync.
    private struct Cache: Codable {
        /// Section id → name. A section that isn't linked to a My Tag category is absent.
        var names: [String: String]?
        /// Section id → Rekordbox My Tag category id.
        var rekordboxIds: [String: String]?
        /// Sections with one tag per track (nil: Energy).
        var single: [String]?
        var tags: [String: [String]] = [:]
        /// Created on the phone, not in Rekordbox yet.
        var phoneTags: [String: [String]] = [:]
    }

    private let cacheKey = "tagsync_tag_sections"
    /// Before Rekordbox was the source: one flat list per section (all origins mixed).
    private let legacyKey = "tagsync_custom_tags"

    private let defaults: UserDefaults
    private var cache = Cache()
    @Published private(set) var categories: [TagCategory] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: cacheKey), let saved = try? JSONDecoder().decode(Cache.self, from: data) {
            cache = saved
        } else if let old = defaults.dictionary(forKey: legacyKey) as? [String: [String]] {
            // The next sync sorts out which of these Rekordbox has; the rest stays as phone tags.
            cache.phoneTags = old.mapValues { $0.filter { !TrackTags.isJunkTag($0) } }
        }
        rebuild()
    }

    /// No tags at all yet: nothing was ever synced.
    var isEmpty: Bool { categories.allSatisfy(\.tags.isEmpty) }

    /// True if the tag was created on the phone and isn't in Rekordbox (yet).
    func isCustom(_ tag: String, inCategoryID categoryID: String) -> Bool {
        cache.phoneTags[categoryID]?.contains(tag) ?? false
    }

    // MARK: – Rekordbox

    /// Follow Rekordbox: section names, new, renamed and deleted tags. `sections` is nil with a
    /// bridge that doesn't send them yet. Returns true if a section now shows another My Tag
    /// category than at the last sync.
    @discardableResult
    func update(tags: [String: [String]], sections: [String: BridgeLibrary.Section]?) -> Bool {
        var moved = false
        if let sections {
            let ids = sections.compactMapValues(\.rekordboxId)
            moved = cache.rekordboxIds != nil && cache.rekordboxIds != ids
            cache.names = sections.mapValues(\.name)
            cache.rekordboxIds = ids
            if sections.values.contains(where: { $0.single != nil }) {
                cache.single = sections.filter { $0.value.single == true }.map(\.key).sorted()
            }
        }
        for (id, list) in tags {
            let new = list.filter { !TrackTags.isJunkTag($0) }
            let known = Set(new.map { $0.lowercased() })
            cache.tags[id] = new
            // Rekordbox has it now: from here on it follows Rekordbox.
            cache.phoneTags[id]?.removeAll { known.contains($0.lowercased()) }
        }
        save()
        return moved
    }

    // MARK: – Tags created on the phone

    func addCustomTag(_ tag: String, toCategoryID categoryID: String) {
        guard let category = categories.first(where: { $0.id == categoryID }) else { return }
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !TrackTags.isJunkTag(trimmed),
              !category.tags.contains(where: { $0.lowercased() == trimmed.lowercased() }) else { return }
        cache.phoneTags[categoryID, default: []].append(trimmed)
        save()
    }

    func removeCustomTag(_ tag: String, fromCategoryID categoryID: String) {
        guard isCustom(tag, inCategoryID: categoryID) else { return }
        cache.phoneTags[categoryID]?.removeAll { $0 == tag }
        save()
        // Also remove from all tracks in TagStore
        TagStore.shared.removeTagFromAllTracks(tag, categoryID: categoryID)
    }

    // MARK: – Persistence

    private func save() {
        if let data = try? JSONEncoder().encode(cache) { defaults.set(data, forKey: cacheKey) }
        rebuild()
    }

    private func rebuild() {
        categories = Self.sections.compactMap { id, defaultName in
            let tags = (cache.tags[id] ?? []) + (cache.phoneTags[id] ?? [])
            // Not linked to a My Tag category (Mac app › Réglages › Tags) and nothing in it: hidden.
            if let names = cache.names, names[id] == nil, tags.isEmpty { return nil }
            return TagCategory(id: id, name: cache.names?[id] ?? defaultName,
                               single: (cache.single ?? ["energy"]).contains(id), tags: tags)
        }
    }
}
