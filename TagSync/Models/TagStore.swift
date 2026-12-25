import Foundation
import Combine

class TagStore: ObservableObject {
    static let shared = TagStore()

    @Published private(set) var tagMap: [String: TrackTags] = [:]
    /// A track's tags changed by hand on the phone (not by a sync): the Défi counts it.
    let editedByHand = PassthroughSubject<String, Never>()

    private let fileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("tagsync_tags.json")
    }()

    init() { load() }

    // MARK: – Read

    func tags(for trackID: String) -> TrackTags { tagMap[trackID] ?? TrackTags() }

    // MARK: – Tri-state toggle
    // none → phone → none  (add/remove on phone)
    // rekordbox → removedFromRekordbox → rekordbox  (remove/restore Rekordbox tag)

    /// Single-select variant: clears all other tags in the category before selecting.
    /// Tapping the already-selected tag deselects it.
    func toggleExclusive(tag: String, inCategory categoryID: String, forTrack trackID: String) {
        var t = tags(for: trackID)
        if t[categoryID].contains(tag) {
            // Tap the active tag → deselect
            t.removeRekordboxTag(tag, categoryID: categoryID)
        } else {
            // Clear all current selections in this category, then select the new tag
            for existing in t[categoryID] { t.removeRekordboxTag(existing, categoryID: categoryID) }
            t.addTag(tag, categoryID: categoryID)
        }
        tagMap[trackID] = t.hasPersistableData ? t : nil
        save()
        editedByHand.send(trackID)
    }

    func toggle(tag: String, inCategory categoryID: String, forTrack trackID: String) {
        var t = tags(for: trackID)
        switch t.state(of: tag) {
        case .none:
            t.addTag(tag, categoryID: categoryID)  // .phone (or back to .rekordbox if it was removed)
        case .phone:
            t[categoryID].remove(tag)          // becomes .none
        case .rekordbox:
            // Remove it and remember the removal so the Wi-Fi bridge deletes it in Rekordbox.
            t.removeRekordboxTag(tag, categoryID: categoryID)
        case .removedFromRekordbox:
            // Legacy state — restore to active (shouldn't be reachable in new UI)
            t[categoryID].insert(tag)
        }
        tagMap[trackID] = t.hasPersistableData ? t : nil
        save()
        editedByHand.send(trackID)
    }

    func setRating(_ rating: Int, forTrack trackID: String) {
        var t = tags(for: trackID)
        t.rating = max(0, min(5, rating))
        tagMap[trackID] = t.hasPersistableData ? t : nil
        save()
    }

    func removeTagFromAllTracks(_ tag: String, categoryID: String) {
        for (id, _) in tagMap {
            var t = tagMap[id]!
            t[categoryID].remove(tag)
            tagMap[id] = t.hasPersistableData ? t : nil
        }
        save()
    }

    func setKey(_ key: String, forTrack trackID: String) {
        var t = tags(for: trackID)
        t.key = key
        tagMap[trackID] = t.hasPersistableData ? t : nil
        save()
    }

    func setGenreOverride(_ genre: String, forTrack trackID: String) {
        var t = tags(for: trackID)
        t.genreOverride = genre.trimmingCharacters(in: .whitespaces)
        tagMap[trackID] = t.hasPersistableData ? t : nil
        save()
    }

    func setLabelOverride(_ label: String, forTrack trackID: String) {
        var t = tags(for: trackID)
        t.labelOverride = label.trimmingCharacters(in: .whitespaces)
        tagMap[trackID] = t.hasPersistableData ? t : nil
        save()
    }

    /// Returns all tracks grouped by their labelOverride, using the full track list for ordering.
    func tracksByLabel(using allTracks: [Track]) -> [String: [Track]] {
        var result: [String: [Track]] = [:]
        for track in allTracks {
            let label = tagMap[track.id]?.labelOverride ?? ""
            guard !label.isEmpty else { continue }
            result[label, default: []].append(track)
        }
        return result
    }

    // MARK: – Rekordbox import resolution
    // Converts "Title|||Artist" placeholder keys → real persistent IDs.
    // Also propagates rekordboxTags from imported entries.

    func resolveImportedKeys(using tracks: [Track]) {
        var toRemove: [String] = []
        var toAdd:    [(String, TrackTags)] = []

        for (key, importedTags) in tagMap {
            guard key.contains("|||") else { continue }
            let parts = key.components(separatedBy: "|||")
            guard parts.count >= 2 else { continue }
            let importTitle  = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let importArtist = parts[1].trimmingCharacters(in: .whitespaces).lowercased()

            guard let match = tracks.first(where: {
                $0.title.lowercased()  == importTitle &&
                $0.artist.lowercased() == importArtist
            }) else { continue }

            let merged = Self.merge(rekordbox: importedTags, into: tagMap[match.id] ?? TrackTags())
            toAdd.append((match.id, merged))
            toRemove.append(key)
        }

        guard !toRemove.isEmpty else { return }
        for k in toRemove { tagMap.removeValue(forKey: k) }
        for (k, v) in toAdd { tagMap[k] = v }
        objectWillChange.send()
        save()
        print("[TagStore] Resolved \(toRemove.count) imported track(s) to persistent IDs")
    }

    /// Merge one Rekordbox entry (from an import file or the Wi-Fi bridge) into the phone's tags.
    /// `safe`: never delete a phone tag because Rekordbox lacks it — keep it as a phone tag
    /// (so it gets pushed) instead. Used for the first bridge sync, when the phone's idea of
    /// "this tag came from Rekordbox" may be wrong (old CSV/marker workflow).
    /// `moved`: a section now shows another My Tag category (Mac setup), so Rekordbox's tags
    /// follow it instead of staying in their old section too. Phone-made tags don't move.
    static func merge(rekordbox rawIncoming: TrackTags, into existing: TrackTags, safe: Bool = false,
                      moved: Bool = false) -> TrackTags {
        let incoming = rawIncoming.removingJunkTags()
        var merged = existing

        // Removals the user made on the phone that Rekordbox still has → keep them pending.
        // Removals Rekordbox no longer has → done, forget them.
        var pending: [String: Set<String>] = [:]
        for (cat, tags) in merged.removedRekordboxTags {
            let still = tags.intersection(incoming.rekordboxTags)
            if !still.isEmpty { pending[cat] = still }
        }
        merged.removedRekordboxTags = pending
        let pendingAll = pending.values.reduce(into: Set<String>()) { $0.formUnion($1) }

        // Snapshot OLD rekordboxTags first so the "was previously removed by user" check is correct.
        let previousRBTags = merged.rekordboxTags
        merged.rekordboxTags = incoming.rekordboxTags.subtracting(pendingAll)

        if moved {
            let fromRekordbox = previousRBTags.intersection(incoming.rekordboxTags)
            let active = merged.energy.union(merged.style).union(merged.components).union(merged.situation)
            for cat in ["energy", "style", "components", "situation"] {
                merged[cat].subtract(fromRekordbox.subtracting(incoming[cat]))
                merged[cat].formUnion(incoming[cat].intersection(fromRekordbox).intersection(active))
            }
        }

        // Purge tags Rekordbox has since removed (only RB-originated ones) — unless safe mode,
        // where they stay active as phone tags.
        let droppedByRekordbox = previousRBTags.subtracting(incoming.rekordboxTags)
        if !safe {
            merged.energy.subtract(droppedByRekordbox)
            merged.style.subtract(droppedByRekordbox)
            merged.components.subtract(droppedByRekordbox)
            merged.situation.subtract(droppedByRekordbox)
        }

        let wasRemovedByUser: (String) -> Bool = { tag in
            pendingAll.contains(tag)
            || (previousRBTags.contains(tag)
                && !merged.energy.contains(tag)
                && !merged.style.contains(tag)
                && !merged.components.contains(tag)
                && !merged.situation.contains(tag))
        }
        for tag in incoming.energy     { if !wasRemovedByUser(tag) { merged.energy.insert(tag) } }
        for tag in incoming.style      { if !wasRemovedByUser(tag) { merged.style.insert(tag) } }
        for tag in incoming.components { if !wasRemovedByUser(tag) { merged.components.insert(tag) } }
        for tag in incoming.situation  { if !wasRemovedByUser(tag) { merged.situation.insert(tag) } }

        // Rating: follow Rekordbox unless the phone has its own edit on top of the last known value.
        if merged.rating == 0 || merged.rating == merged.rekordboxRating {
            if incoming.rating > 0 || merged.rekordboxRating > 0 { merged.rating = incoming.rating }
        }
        merged.rekordboxRating = incoming.rating

        if !incoming.rekordboxGenre.isEmpty { merged.rekordboxGenre = incoming.rekordboxGenre }
        if !incoming.rekordboxLabel.isEmpty { merged.rekordboxLabel = incoming.rekordboxLabel }
        if !incoming.key.isEmpty { merged.key = incoming.key }
        if incoming.bpm > 0 { merged.bpm = incoming.bpm }
        return merged
    }

    // MARK: – Re-linking (iOS gave tracks new IDs)

    /// Move tags to the new IDs. A track that already has tags under its new ID keeps them.
    /// Returns the old IDs that couldn't move for that reason.
    func relink(_ moves: [String: String]) -> Set<String> {
        var kept = Set<String>()
        for (old, new) in moves {
            guard let t = tagMap[old] else { continue }
            if tagMap[new] != nil { kept.insert(old); continue }
            tagMap[new] = t
            tagMap[old] = nil
        }
        save()
        return kept
    }

    // MARK: – Wi-Fi bridge

    /// Merge a /library payload from the bridge. Keys are "Title|||Artist" as in Rekordbox.
    /// Returns the number of phone tracks that were matched.
    @discardableResult
    func applyBridgeLibrary(_ library: [String: TrackTags], tracksByTitleArtist: [String: Track],
                            safe: Bool, moved: Bool = false) -> Int {
        var matched = 0
        // Merged into a copy, published once: changing `tagMap` track by track redrew every
        // screen thousands of times and froze scrolling during a sync.
        var map = tagMap
        for (key, incoming) in library {
            guard let track = tracksByTitleArtist[key.lowercased()] else { continue }
            let before = map[track.id] ?? TrackTags()
            var merged = Self.merge(rekordbox: incoming, into: before, safe: safe, moved: moved)
            // Label cleared in Rekordbox (e.g. a wrong label removed on the Mac): drop the phone's
            // copy of that label too. A label the phone set itself (different value) stays.
            if incoming.rekordboxLabel.isEmpty, !before.rekordboxLabel.isEmpty {
                if merged.labelOverride == before.rekordboxLabel { merged.labelOverride = "" }
                merged.rekordboxLabel = ""
            }
            map[track.id] = merged.hasPersistableData ? merged : nil
            matched += 1
        }
        tagMap = map
        save()
        return matched
    }

    /// Forget what the phone believes Rekordbox has (rating/genre/label baselines).
    /// Used when the bridge points at a different Rekordbox library: the next sync then
    /// keeps every phone value and sends it. Tags are covered by the safe merge.
    func resetRekordboxBaseline() {
        for (key, var tt) in tagMap {
            tt.rekordboxRating = 0
            tt.rekordboxGenre = ""
            tt.rekordboxLabel = ""
            tagMap[key] = tt.hasPersistableData ? tt : nil
        }
        save()
    }

    /// Phone edits Rekordbox doesn't have yet, in the bridge's POST /changes format.
    /// Whether a sync would send anything, without building the changes: it stops at the first
    /// edit found, so the toolbar can ask it after every tag edit.
    func hasBridgeChanges(tracks: [Track]) -> Bool {
        let categories = ["energy", "style", "components", "situation"]
        for track in tracks {
            guard let t = tagMap[track.id] else { continue }
            if t.rating > 0 && t.rating != t.rekordboxRating { return true }
            if !t.genreOverride.isEmpty && t.genreOverride != t.rekordboxGenre { return true }
            if !t.labelOverride.isEmpty && t.labelOverride != t.rekordboxLabel { return true }
            for cat in categories {
                if !(t.removedRekordboxTags[cat] ?? []).isEmpty { return true }
                if t[cat].subtracting(t.rekordboxTags).contains(where: { !TrackTags.isJunkTag($0) }) { return true }
            }
        }
        return false
    }

    func bridgeChanges(tracks: [Track]) -> [BridgeChange] {
        let categories = ["energy", "style", "components", "situation"]
        var changes: [BridgeChange] = []
        for track in tracks {
            guard let t = tagMap[track.id] else { continue }
            var change = BridgeChange(title: track.title, artist: track.artist)
            for cat in categories {
                for tag in t[cat].subtracting(t.rekordboxTags).sorted() where !TrackTags.isJunkTag(tag) {
                    change.addTags.append(.init(category: cat, name: tag))
                }
                for tag in (t.removedRekordboxTags[cat] ?? []).sorted() {
                    change.removeTags.append(.init(category: cat, name: tag))
                }
            }
            if t.rating > 0 && t.rating != t.rekordboxRating { change.rating = t.rating }
            if !t.genreOverride.isEmpty && t.genreOverride != t.rekordboxGenre { change.genre = t.genreOverride }
            if !t.labelOverride.isEmpty && t.labelOverride != t.rekordboxLabel { change.label = t.labelOverride }
            if !change.isEmpty { changes.append(change) }
        }
        return changes
    }

    // MARK: – Export CSV

    func exportCSV(tracks: [Track]) -> String {
        var lines = ["Title,Artist,Album,BPM,Key,LibraryRating,MyRating,Genre,Label,Energy,Style,Components,Situation"]
        for track in tracks {
            let t = tags(for: track.id)
            let row = [
                csvEscape(track.title),
                csvEscape(track.artist),
                csvEscape(track.album),
                track.bpm > 0 ? String(format: "%.2f", track.bpm) : "",
                csvEscape(t.key),
                track.libraryRating > 0 ? "\(track.libraryRating)" : "",
                t.rating > 0 ? "\(t.rating)" : "",
                csvEscape(t.genreOverride),
                csvEscape(t.labelOverride),
                csvEscape(t.energy.sorted().joined(separator: ";")),
                csvEscape(t.style.sorted().joined(separator: ";")),
                csvEscape(t.components.sorted().joined(separator: ";")),
                csvEscape(t.situation.sorted().joined(separator: ";"))
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n")
    }

    /// True when the track has at least one phone-side change that Rekordbox doesn't
    /// already know about: phone-only category tags, a rating that differs from the
    /// Music library, a genre override that differs from the original, or any label override.
    func hasExportableChanges(for track: Track) -> Bool {
        let t = tags(for: track.id)
        // Phone-added category tags (not sourced from a Rekordbox import)
        let allActive = t.energy.union(t.style).union(t.components).union(t.situation)
        if !allActive.subtracting(t.rekordboxTags).isEmpty { return true }
        // Rating override that actually differs from the Music library value
        if t.rating > 0 && t.rating != track.libraryRating && t.rating != t.rekordboxRating { return true }
        // Genre override that isn't just repeating the track's existing genre
        if !t.genreOverride.isEmpty && t.genreOverride != track.genre
            && t.genreOverride != t.rekordboxGenre { return true }
        // Label override that Rekordbox doesn't already have
        if !t.labelOverride.isEmpty && t.labelOverride != t.rekordboxLabel { return true }
        // Rekordbox tags removed on the phone, not yet removed in Rekordbox
        if t.hasPendingRemovals { return true }
        return false
    }

    func exportTaggedCSV(tracks: [Track]) -> String {
        exportCSV(tracks: tracks.filter { hasExportableChanges(for: $0) })
    }

    // MARK: – Persistence

    /// Copy tagsync_tags.json to Documents/Backups/ (visible in Files / Finder). Keeps the last 20.
    @discardableResult
    func backup(reason: String) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return nil }
        let dir = fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = dir.appendingPathComponent("tagsync_tags.\(stamp).\(reason).json")
        do { try fm.copyItem(at: fileURL, to: dest) } catch {
            print("[TagStore] Backup failed: \(error)"); return nil
        }
        let all = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("tagsync_tags.") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for old in all.dropLast(20) { try? fm.removeItem(at: old) }
        return dest
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(tagMap)
            try data.write(to: fileURL, options: .atomic)
        } catch { print("TagStore save error: \(error)") }
    }

    private func load() {
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data    = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: TrackTags].self, from: data) {
            tagMap = decoded
        }

        // Migration 1: clear legacy "removedFromRekordbox" state.
        // Tags that were in rekordboxTags but absent from every category set were
        // the old "removed" sentinel — no longer needed.
        var migrationDirty = false
        for (key, var tt) in tagMap {
            let orphaned = tt.rekordboxTags.filter { tag in
                !tt.energy.contains(tag) && !tt.style.contains(tag)
                && !tt.components.contains(tag) && !tt.situation.contains(tag)
            }
            if !orphaned.isEmpty {
                tt.rekordboxTags.subtract(orphaned)
                tagMap[key] = tt
                migrationDirty = true
            }
        }
        if migrationDirty { save() }

        // Migration 2 (one-time): purge phantom tags that crept in from old imports
        // that parsed raw comment text (e.g. "Visit https://...") as tag values.
        // A tag is "phantom" if it is not in the predefined list AND not in
        // rekordboxTags (so it isn't a legitimate Rekordbox-sourced tag either).
        let phantomCleanupKey = "tagsync_phantomCleanup_v1"
        // (Skipped without a tag list: everything would look like a phantom.)
        if !UserDefaults.standard.bool(forKey: phantomCleanupKey), !TagDefinitions.shared.isEmpty {
            let predefined = Set(TagDefinitions.shared.categories.flatMap(\.tags))
            var phantomDirty = false
            for (key, var tt) in tagMap {
                let allActive = tt.energy.union(tt.style).union(tt.components).union(tt.situation)
                let phantoms  = allActive.filter { !predefined.contains($0) && !tt.rekordboxTags.contains($0) }
                if !phantoms.isEmpty {
                    tt.energy.subtract(phantoms)
                    tt.style.subtract(phantoms)
                    tt.components.subtract(phantoms)
                    tt.situation.subtract(phantoms)
                    tagMap[key] = tt
                    phantomDirty = true
                }
            }
            if phantomDirty { save() }
            UserDefaults.standard.set(true, forKey: phantomCleanupKey)
            print("[TagStore] Phantom tag cleanup complete")
        }

        // Cleanup (every launch, cheap): drop "tags" that are really links copied from
        // old Comments fields (e.g. "Visit https://….bandcamp.com"). Backed up first.
        if tagMap.values.contains(where: { $0.containsJunkTags }) {
            backup(reason: "before-url-cleanup")
            var removed = 0
            for (key, tt) in tagMap where tt.containsJunkTags {
                let cleaned = tt.removingJunkTags()
                removed += 1
                tagMap[key] = cleaned.hasPersistableData ? cleaned : nil
            }
            save()
            print("[TagStore] Removed link-like tags from \(removed) track(s)")
        }

        // Merge fresh Rekordbox import file if present
        let docs      = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let importURL = docs.appendingPathComponent("tagsync_import.json")
        guard FileManager.default.fileExists(atPath: importURL.path),
              let importData = try? Data(contentsOf: importURL),
              let imported   = try? JSONDecoder().decode([String: TrackTags].self, from: importData)
        else { return }

        var changed = false
        for (key, incoming) in imported {
            var existing = tagMap[key] ?? TrackTags()

            // Snapshot OLD rekordboxTags BEFORE overwriting — needed to detect
            // tags the user previously removed on phone (they were in rekordboxTags
            // but absent from category sets). Using the NEW set here would falsely
            // mark every first-time import as "previously removed".
            let previousRBTags = existing.rekordboxTags

            // Update rekordboxTags from the import
            existing.rekordboxTags = incoming.rekordboxTags

            // Tags that Rekordbox previously had but no longer has → purge from
            // category sets so stale/phantom entries don't linger on the phone.
            // We only purge tags that came from Rekordbox (were in previousRBTags);
            // phone-added tags (not in previousRBTags) are never touched.
            let droppedByRekordbox = previousRBTags.subtracting(incoming.rekordboxTags)
            existing.energy.subtract(droppedByRekordbox)
            existing.style.subtract(droppedByRekordbox)
            existing.components.subtract(droppedByRekordbox)
            existing.situation.subtract(droppedByRekordbox)

            // "previously removed by user" = tag was known to come from Rekordbox
            // (previousRBTags) AND was not in any active category set on the phone.
            let wasRemovedByUser: (String) -> Bool = { tag in
                previousRBTags.contains(tag)
                && !existing.energy.contains(tag)
                && !existing.style.contains(tag)
                && !existing.components.contains(tag)
                && !existing.situation.contains(tag)
            }

            // Add Rekordbox tags to category sets, respecting previous user removals
            for tag in incoming.energy     { if !wasRemovedByUser(tag) { existing.energy.insert(tag) } }
            for tag in incoming.style      { if !wasRemovedByUser(tag) { existing.style.insert(tag) } }
            for tag in incoming.components { if !wasRemovedByUser(tag) { existing.components.insert(tag) } }
            for tag in incoming.situation  { if !wasRemovedByUser(tag) { existing.situation.insert(tag) } }

            if incoming.rating > 0 && existing.rating == 0 { existing.rating = incoming.rating }
            // Key and BPM always come from Rekordbox analysis — overwrite unconditionally.
            if !incoming.key.isEmpty { existing.key = incoming.key }
            if incoming.bpm > 0 { existing.bpm = incoming.bpm }

            tagMap[key] = existing
            changed = true
        }
        if changed {
            save()
            try? FileManager.default.removeItem(at: importURL)
            print("[TagStore] Merged Rekordbox import (\(imported.count) entries)")
        }

        // Process synced-tags marker produced by rekordbox_write_mytags.py.
        // The file lists every My Tag value that was successfully written to the
        // Rekordbox DB so the app can flip phone-only tags to .rekordbox state.
        let syncURL = docs.appendingPathComponent("tagsync_rb_synced.json")
        if FileManager.default.fileExists(atPath: syncURL.path),
           let syncData    = try? Data(contentsOf: syncURL),
           let syncPayload = try? JSONDecoder().decode([String: [String]].self, from: syncData),
           let syncedTags  = syncPayload["synced_tags"] {

            let syncedSet = Set(syncedTags)
            var syncChanged = false
            for (id, var tt) in tagMap {
                let allActive = tt.energy.union(tt.style).union(tt.components).union(tt.situation)
                let toMark = allActive.intersection(syncedSet)
                if !toMark.isEmpty {
                    tt.rekordboxTags.formUnion(toMark)
                    tagMap[id] = tt
                    syncChanged = true
                }
            }
            if syncChanged { save() }
            try? FileManager.default.removeItem(at: syncURL)
            print("[TagStore] Marked \(syncedTags.count) tag value(s) as synced to Rekordbox")
        }
    }

    private func csvEscape(_ s: String) -> String {
        guard s.contains(",") || s.contains("\"") || s.contains("\n") else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
