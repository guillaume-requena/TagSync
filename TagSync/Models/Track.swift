import Foundation
import MediaPlayer

struct Track: Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let genre: String
    let bpm: Double
    let libraryRating: Int
    let persistentID: MPMediaEntityPersistentID
}

// MARK: – Tag state

/// The origin/state of a single tag on a track.
enum TagState {
    case none                  // not set anywhere — gray circle
    case phone                 // added on iPhone — green filled
    case rekordbox             // set in Rekordbox, untouched — red filled
    case removedFromRekordbox  // was in Rekordbox, removed on iPhone — red outline (minus)
}

// MARK: – TrackTags

struct TrackTags: Codable {
    // ── Active tags (what is currently "on") ────────────────────────────────
    var energy:     Set<String> = []
    var style:      Set<String> = []
    var components: Set<String> = []
    var situation:  Set<String> = []
    var rating: Int    = 0
    var key:    String = ""
    var bpm:    Double = 0   // from Rekordbox XML; 0 if not imported

    // ── Source tracking ──────────────────────────────────────────────────────
    /// Tags that came from Rekordbox's Comments field (flat, category-agnostic).
    /// A tag is "rekordbox" if it's here AND in a category set.
    /// A tag is "removedFromRekordbox" if it's here but NOT in any category set.
    var rekordboxTags: Set<String> = []
    var genreOverride: String = ""
    var labelOverride: String = ""

    // MARK: Helpers

    func state(of tag: String) -> TagState {
        let active = energy.contains(tag) || style.contains(tag)
                  || components.contains(tag) || situation.contains(tag)
        let fromRB = rekordboxTags.contains(tag)
        if  active &&  fromRB { return .rekordbox }
        if  active && !fromRB { return .phone }
        if !active &&  fromRB { return .removedFromRekordbox }
        return .none
    }

    /// Used for the tag icon in the row — only true when the user has set at
    /// least one My Tag category value.
    var isEmpty: Bool {
        energy.isEmpty && style.isEmpty && components.isEmpty && situation.isEmpty
    }

    /// Used to decide whether to keep or delete the tagMap entry.
    /// Keeps the entry alive as long as there is ANY stored data
    /// (tags, rating, key, or RB tracking) so nothing is accidentally lost.
    var hasPersistableData: Bool {
        !energy.isEmpty || !style.isEmpty || !components.isEmpty || !situation.isEmpty
        || rating > 0 || !key.isEmpty || bpm > 0 || !rekordboxTags.isEmpty
        || !genreOverride.isEmpty || !labelOverride.isEmpty
    }

    var totalCount: Int {
        energy.count + style.count + components.count + situation.count
    }

    subscript(categoryID: String) -> Set<String> {
        get {
            switch categoryID {
            case "energy":     return energy
            case "style":      return style
            case "components": return components
            case "situation":  return situation
            default:           return []
            }
        }
        set {
            switch categoryID {
            case "energy":     energy     = newValue
            case "style":      style      = newValue
            case "components": components = newValue
            case "situation":  situation  = newValue
            default: break
            }
        }
    }

    // MARK: Codable — tolerates missing/extra fields (forward & backward compat)

    init(energy: Set<String> = [], style: Set<String> = [],
         components: Set<String> = [], situation: Set<String> = [],
         rating: Int = 0, key: String = "", bpm: Double = 0,
         rekordboxTags: Set<String> = [], genreOverride: String = "",
         labelOverride: String = "") {
        self.energy = energy; self.style = style
        self.components = components; self.situation = situation
        self.rating = rating; self.key = key; self.bpm = bpm
        self.rekordboxTags = rekordboxTags
        self.genreOverride = genreOverride
        self.labelOverride = labelOverride
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        energy        = (try? c.decodeIfPresent(Set<String>.self, forKey: .energy))        ?? []
        style         = (try? c.decodeIfPresent(Set<String>.self, forKey: .style))         ?? []
        components    = (try? c.decodeIfPresent(Set<String>.self, forKey: .components))    ?? []
        situation     = (try? c.decodeIfPresent(Set<String>.self, forKey: .situation))     ?? []
        rating        = (try? c.decodeIfPresent(Int.self,         forKey: .rating))        ?? 0
        key           = (try? c.decodeIfPresent(String.self,      forKey: .key))           ?? ""
        bpm           = (try? c.decodeIfPresent(Double.self,      forKey: .bpm))           ?? 0
        rekordboxTags = (try? c.decodeIfPresent(Set<String>.self, forKey: .rekordboxTags)) ?? []
        genreOverride = (try? c.decodeIfPresent(String.self,      forKey: .genreOverride)) ?? ""
        labelOverride = (try? c.decodeIfPresent(String.self,      forKey: .labelOverride)) ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case energy, style, components, situation, rating, key, bpm, rekordboxTags, genreOverride, labelOverride
    }
}
