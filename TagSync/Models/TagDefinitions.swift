import Foundation

struct TagCategory: Identifiable {
    let id: String
    let name: String
    var tags: [String]
}

class TagDefinitions: ObservableObject {
    static let shared = TagDefinitions()

    private let customTagsKey = "tagsync_custom_tags"

    // The fixed built-in tags — never changes at runtime
    private static let builtIn: [String: [String]] = [
        "energy":     ["Low", "Low-mid", "High-mid", "High", "To the roof"],
        "style":      ["Melodic", "Melancholic", "Energic", "Groovy", "Joyful",
                       "Trancy", "Dark", "Ghetto", "Slow Groove", "Epic",
                       "Spacey", "Disco", "Slow", "Hot", "Deep",
                       "Cheesy", "Eary", "Housy", "Retro"],
        "components": ["Synth", "Vocal", "Beat", "Sub Bass", "Percussion",
                       "Piano", "Bassy", "Break", "Reverbs", "Acid"],
        "situation":  ["Build up", "Bridge", "Intro", "Mainstream", "Rave"]
    ]

    @Published var categories: [TagCategory] = [
        TagCategory(id: "energy",     name: "Energy",
                    tags: ["Low", "Low-mid", "High-mid", "High", "To the roof"]),
        TagCategory(id: "style",      name: "Style",
                    tags: ["Melodic", "Melancholic", "Energic", "Groovy", "Joyful",
                           "Trancy", "Dark", "Ghetto", "Slow Groove", "Epic",
                           "Spacey", "Disco", "Slow", "Hot", "Deep",
                           "Cheesy", "Eary", "Housy", "Retro"]),
        TagCategory(id: "components", name: "Components",
                    tags: ["Synth", "Vocal", "Beat", "Sub Bass", "Percussion",
                           "Piano", "Bassy", "Break", "Reverbs", "Acid"]),
        TagCategory(id: "situation",  name: "Situation",
                    tags: ["Build up", "Bridge", "Intro", "Mainstream", "Rave"])
    ]

    init() { loadCustomTags() }

    // MARK: – Query

    /// True if the tag was added via "+" on the phone (not in the built-in list).
    func isCustom(_ tag: String, inCategoryID categoryID: String) -> Bool {
        !(Self.builtIn[categoryID]?.contains(tag) ?? false)
    }

    // MARK: – Write

    func addCustomTag(_ tag: String, toCategoryID categoryID: String) {
        guard let idx = categories.firstIndex(where: { $0.id == categoryID }) else { return }
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !TrackTags.isJunkTag(trimmed),
              !categories[idx].tags.contains(trimmed) else { return }
        categories[idx].tags.append(trimmed)
        saveCustomTags()
    }

    func removeCustomTag(_ tag: String, fromCategoryID categoryID: String) {
        // Only allow removing tags that aren't built-in
        guard isCustom(tag, inCategoryID: categoryID) else { return }
        guard let idx = categories.firstIndex(where: { $0.id == categoryID }) else { return }
        categories[idx].tags.removeAll { $0 == tag }
        saveCustomTags()
        // Also remove from all tracks in TagStore
        TagStore.shared.removeTagFromAllTracks(tag, categoryID: categoryID)
    }

    // MARK: – Persistence

    private func saveCustomTags() {
        var extras: [String: [String]] = [:]
        for cat in categories {
            extras[cat.id] = cat.tags
        }
        UserDefaults.standard.set(extras, forKey: customTagsKey)
    }

    private func loadCustomTags() {
        guard let saved = UserDefaults.standard.dictionary(forKey: customTagsKey) as? [String: [String]] else { return }
        for i in categories.indices {
            if let savedTags = saved[categories[i].id] {
                var merged = categories[i].tags
                for t in savedTags where !merged.contains(t) && !TrackTags.isJunkTag(t) {
                    merged.append(t)
                }
                categories[i].tags = merged
            }
        }
        // Persist the list without link-like tags if any were dropped.
        if saved.values.contains(where: { $0.contains(where: TrackTags.isJunkTag) }) { saveCustomTags() }
    }
}
