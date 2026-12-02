/// Your labels: the list offered by the label pickers on the iPhone and the Mac
/// (and the only labels fill_labels.py may add on its own). Shared by both apps.
enum KnownLabels {
    static let all: [String] = [
        "240 KM/H", "2FAST4YOU", "39 Records", "9FINITY", "Afterlife", "atöm", "AURA",
        "Basement Beats", "Body Language Berlin", "COR", "Get In Line", "Grüv", "Harmony Rec.",
        "HATE", "Hess Publica", "Hessle Audio", "High Hoops", "HOMODROP", "Hot Meal Records",
        "Kalahari Oyster Cult", "Lumière Noire", "Maricas Records", "Molekül", "Monnom Black",
        "Musa", "Mutual Rytm", "Punctuality", "Ritmo Fatale", "Rotten City Records",
        "Step Ball Chain", "TETE VIDE", "Zone"
    ]

    /// Label name → its logo in LabelLogos.xcassets (shared by both apps).
    static let logos: [String: String] = [
        "240 KM/H":            "Labels/240KMH",
        "2FAST4YOU":           "Labels/2FAST4YOU",
        "Afterlife":           "Labels/Afterlife",
        "Body Language Berlin":"Labels/BodyLanguageBerlin",
        "Hess Publica":        "Labels/HessPublica",
        "TETE VIDE":           "Labels/TETEVIDE",
        "Maricas Records":     "Labels/MaricasRecords",
        "Molekül":             "Labels/Molekul",
        "atöm":                "Labels/Atom",
        "Kalahari Oyster Cult":"Labels/KalahariOysterCult",
        "Get In Line":         "Labels/GetInLine",
        "9FINITY":             "Labels/9FINITY",
        "Punctuality":         "Labels/Punctuality",
        "HOMODROP":            "Labels/HOMODROP",
        "Step Ball Chain":     "Labels/StepBallChain",
        "Musa":                "Labels/Musa",
        "Lumière Noire":       "Labels/LumiereNoire",
        "Ritmo Fatale":        "Labels/RitmoFatale",
        "Mutual Rytm":         "Labels/MutualRytm",
        "AURA":                "Labels/AURA",
        "High Hoops":          "Labels/HighHoops",
        "39 Records":          "Labels/39Records",
        "HATE":                "Labels/HATE",
        "Harmony Rec.":        "Labels/HarmonyRec",
        "Basement Beats":      "Labels/BasementBeats",
        "Grüv":                "Labels/GRUV",
        "Zone":                "Labels/Zone",
        "Hot Meal Records":    "Labels/HotMealRecords",
        "Rotten City Records": "Labels/RottenCityRecords",
        "Hessle Audio":        "Labels/HessleAudio",
        "Monnom Black":        "Labels/MonnomBlack",
        "Correspondant":       "Labels/Correspondant",
        "COR":                 "Labels/Correspondant"
    ]
}
