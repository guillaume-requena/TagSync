#!/usr/bin/env python3
"""
rekordbox_import_tags.py
------------------------
Reads your Rekordbox XML library and produces TWO files:

  tagsync_import.json        — track metadata (BPM, Rating, Key, My Tags if any)
  tagsync_playlists_import.json — your Rekordbox playlists

Usage:
    python3 rekordbox_import_tags.py --xml data/rekordbox.xml

How to export your Rekordbox XML:
    Rekordbox > Preferences > Advanced > rekordbox xml > set export path, click Export

How to get the files into TagSync on your iPhone:
    1. Run this script in the same folder
    2. Connect iPhone, open Finder > your iPhone > Files > TagSync
    3. Drag BOTH .json files into the TagSync app folder
    4. Launch (or relaunch) TagSync — tags and playlists will be imported automatically

IMPORTANT — about "My Tags":
    Rekordbox's built-in "My Tag" coloured-label system is stored in Rekordbox's
    proprietary database and is NOT included in the XML export.
    This script reads BPM, Rating (0-5 stars) and musical Key (Camelot notation)
    which ARE exported.
    If you stored text tags in the Comments or Grouping fields those will also
    be picked up and matched against TagSync's categories.
    Run with --debug to see exactly which fields each track has in the XML.
"""

import argparse
import json
import re
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

# ── Camelot wheel: standard notation → Camelot key ───────────────────────────

STD_TO_CAMELOT: dict[str, str] = {
    "abm": "1A",  "g#m": "1A",
    "ebm": "2A",  "d#m": "2A",
    "bbm": "3A",  "a#m": "3A",
    "fm":  "4A",
    "cm":  "5A",
    "gm":  "6A",
    "dm":  "7A",
    "am":  "8A",
    "em":  "9A",
    "bm":  "10A",
    "f#m": "11A", "gbm": "11A",
    "c#m": "12A", "dbm": "12A",
    "b":   "1B",
    "f#":  "2B",  "gb":  "2B",
    "db":  "3B",  "c#":  "3B",
    "ab":  "4B",  "g#":  "4B",
    "eb":  "5B",  "d#":  "5B",
    "bb":  "6B",  "a#":  "6B",
    "f":   "7B",
    "c":   "8B",
    "g":   "9B",
    "d":   "10B",
    "a":   "11B",
    "e":   "12B",
}


def normalise_key(raw: str) -> str:
    """Return Camelot notation for a Rekordbox Tonality string (e.g. '8A', 'Am', 'C')."""
    if not raw:
        return ""
    clean = raw.strip()
    if re.match(r"^\d{1,2}[AaBb]$", clean):
        return clean[:-1] + clean[-1].upper()
    norm = clean.lower().replace(" ", "")
    norm = re.sub(r"(maj|major)$", "", norm)
    norm = re.sub(r"(min|minor)$", "m", norm)
    return STD_TO_CAMELOT.get(norm, clean)


# ── TagSync category mapping ──────────────────────────────────────────────────

CATEGORY_MAP: dict[str, str] = {}

ENERGY_TAGS    = ["Low", "Low-mid", "High-mid", "High", "To the roof"]
STYLE_TAGS     = ["Melodic", "Melancholic", "Energic", "Groovy", "Joyful",
                  "Trancy", "Dark", "Ghetto", "Slow Groove", "Epic",
                  "Spacey", "Disco", "Slow", "Hot", "Deep",
                  "Cheesy", "Eary", "Housy", "Retro"]
COMPONENT_TAGS = ["Synth", "Vocal", "Beat", "Sub Bass", "Percussion",
                  "Piano", "Bassy", "Break", "Reverbs", "Acid"]
SITUATION_TAGS = ["Build up", "Bridge", "Intro", "Mainstream", "Rave"]

for t in ENERGY_TAGS:    CATEGORY_MAP[t.lower()] = "energy"
for t in STYLE_TAGS:     CATEGORY_MAP[t.lower()] = "style"
for t in COMPONENT_TAGS: CATEGORY_MAP[t.lower()] = "components"
for t in SITUATION_TAGS: CATEGORY_MAP[t.lower()] = "situation"


def categorise(tag: str) -> tuple[str, str]:
    clean = tag.strip()
    cat = CATEGORY_MAP.get(clean.lower(), "situation")
    return cat, clean


def parse_rekordbox_my_tags(raw: str) -> list[str]:
    """
    Parse Rekordbox's My Tag → Comments sync format: /* Low / Slow / Housy / Synth */
    Returns the list of tag strings, or [] if the format doesn't match.
    """
    if not raw:
        return []
    m = re.search(r"/\*\s*(.*?)\s*\*/", raw)
    if not m:
        return []
    return [t.strip() for t in m.group(1).split("/") if t.strip()]


def parse_tag_text(raw: str) -> list[str]:
    """Fallback parser for other comment formats (legacy)."""
    if not raw:
        return []
    result: list[str] = []
    if "[" in raw and "]" in raw:
        chunks = re.split(r"\[(?:Energy|Style|Components|Situation)\]\s*", raw)
        for chunk in chunks:
            result.extend(p.strip() for p in chunk.split("|") if p.strip())
        return result
    for sep in ["|", "\\"]:
        raw = raw.replace(sep, ",")
    parts = [p.strip() for p in raw.split(",") if p.strip()]
    prefixes = {"energy", "style", "components", "component", "situation"}
    for part in parts:
        sub = part.split("/")
        if len(sub) == 2 and sub[0].strip().lower() in prefixes:
            result.append(sub[1].strip())
        elif part.lower() not in prefixes:
            result.append(part)
    return result


# ── Playlist extraction ───────────────────────────────────────────────────────

def extract_playlists(
    root: ET.Element,
    track_by_id: dict[str, dict[str, str]],
    debug: bool = False,
) -> list[dict]:
    """
    Parse <PLAYLISTS> from Rekordbox XML.
    Returns list of {"name": str, "tracks": [{"title": str, "artist": str}]}
    Skips the built-in "All Tracks" node (Type=0, root-level).
    """
    results: list[dict] = []

    playlists_root = root.find("PLAYLISTS")
    if playlists_root is None:
        if debug:
            print("[DEBUG] No <PLAYLISTS> section found in XML")
        return results

    def walk(node: ET.Element, path: str = "") -> None:
        node_type  = node.get("Type", "0")
        node_name  = node.get("Name", "")
        full_path  = f"{path}/{node_name}".lstrip("/")

        if node_type == "1":
            # It's a playlist — `path` is the full parent folder path (e.g. "ROOT/Selecta/VDXXL")
            tracks: list[dict[str, str]] = []
            for child in node:
                if child.tag == "TRACK":
                    key = child.get("Key", "")
                    info = track_by_id.get(key)
                    if info:
                        tracks.append({"title": info["title"], "artist": info["artist"]})
            if tracks:
                # Strip the leading "ROOT" segment from the parent path to get the
                # folder path used by the iOS app (e.g. "ROOT/Selecta/VDXXL" → "Selecta/VDXXL")
                folder_path = path
                if folder_path == "ROOT":
                    folder_path = ""
                elif folder_path.startswith("ROOT/"):
                    folder_path = folder_path[len("ROOT/"):]

                if debug:
                    print(f"[DEBUG] Playlist '{node_name}' in '{folder_path}': {len(tracks)} tracks")
                results.append({
                    "name":       node_name,
                    "folderPath": folder_path,
                    "tracks":     tracks,
                })
        else:
            # It's a folder — recurse
            for child in node:
                walk(child, full_path)

    for child in playlists_root:
        walk(child)

    return results


# ── Main ──────────────────────────────────────────────────────────────────────

def main() -> None:
    parser = argparse.ArgumentParser(
        description="Export Rekordbox metadata → TagSync JSON"
    )
    parser.add_argument("--xml", required=True,
                        help="Path to rekordbox.xml")
    parser.add_argument("--out", default=None,
                        help="Output tags JSON (default: data/tagsync_import.json)")
    parser.add_argument("--playlists-out", default=None,
                        help="Output playlists JSON (default: data/tagsync_playlists_import.json)")
    parser.add_argument("--debug", action="store_true",
                        help="Print details about each track's XML fields")
    args = parser.parse_args()

    xml_path = Path(args.xml)
    if not xml_path.exists():
        sys.exit(f"[Error] File not found: {xml_path}")

    # Default output into data/ next to the script
    script_dir = Path(__file__).parent
    data_dir   = script_dir / "data"
    data_dir.mkdir(exist_ok=True)

    out_path = Path(args.out) if args.out else data_dir / "tagsync_import.json"
    pl_path  = Path(args.playlists_out) if args.playlists_out else data_dir / "tagsync_playlists_import.json"

    tree = ET.parse(xml_path)
    root = tree.getroot()

    # Build title+artist → tags, and trackID → title/artist lookup for playlists
    result:       dict[str, dict] = {}
    track_by_id:  dict[str, dict[str, str]] = {}

    track_count   = 0
    exported_count = 0

    for track in root.iter("TRACK"):
        title  = (track.get("Name")   or "").strip()
        artist = (track.get("Artist") or "").strip()
        tid    = track.get("TrackID", "")

        if not title:
            continue
        track_count += 1

        # Store for playlist resolution
        if tid:
            track_by_id[tid] = {"title": title, "artist": artist}

        # ── BPM ───────────────────────────────────────────────────────────────
        bpm_value: float = 0.0
        for child in track:
            if child.tag == "TEMPO":
                try:
                    v = float(child.get("Bpm", "0"))
                    if v > 0:
                        bpm_value = v
                        break
                except ValueError:
                    pass
        if bpm_value == 0:
            try:
                bpm_value = float(track.get("AverageBpm") or "0")
            except ValueError:
                pass

        # ── Key ───────────────────────────────────────────────────────────────
        key_value = normalise_key(track.get("Tonality") or "")

        # ── Rating ────────────────────────────────────────────────────────────
        try:
            rb_rating = int(track.get("Rating", "0") or "0")
            star_rating = round(rb_rating / 51) if rb_rating > 5 else rb_rating
        except ValueError:
            star_rating = 0

        # ── My Tags via Rekordbox "Comments sync" (/* Low / Slow / Housy */) ──
        comments_raw = (track.get("Comments") or "").strip()
        my_tag_list  = parse_rekordbox_my_tags(comments_raw)

        # Fallback: parse other comment formats (legacy / no My Tag sync)
        if not my_tag_list and comments_raw:
            my_tag_list = parse_tag_text(comments_raw)

        if args.debug and my_tag_list:
            print(f"[DEBUG] {title!r}: my_tags={my_tag_list}")

        tags: dict = {
            "energy":       [],
            "style":        [],
            "components":   [],
            "situation":    [],
            "rekordboxTags": [],   # flat list — all tags from Rekordbox Comments
            "rating":       star_rating,
            "bpm":          round(bpm_value, 2),
            "key":          key_value,
        }
        for raw_tag in my_tag_list:
            cat, clean = categorise(raw_tag)
            if clean and isinstance(tags[cat], list) and clean not in tags[cat]:
                tags[cat].append(clean)
            if clean and clean not in tags["rekordboxTags"]:
                tags["rekordboxTags"].append(clean)

        # Include if has BPM, rating, key, or any tags
        has_any = (bpm_value > 0 or star_rating > 0 or key_value
                   or any(tags[k] for k in ("energy", "style", "components", "situation")))
        if not has_any:
            continue

        key_str = f"{title}|||{artist}"
        result[key_str] = tags
        exported_count += 1

    # ── Write track metadata ──────────────────────────────────────────────────
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(result, f, indent=2, ensure_ascii=False)

    print(f"[Tags]      Scanned {track_count} tracks, exported {exported_count} → {out_path}")

    # ── Extract and write playlists ───────────────────────────────────────────
    playlists = extract_playlists(root, track_by_id, debug=args.debug)
    with open(pl_path, "w", encoding="utf-8") as f:
        json.dump(playlists, f, indent=2, ensure_ascii=False)

    print(f"[Playlists] Exported {len(playlists)} playlist(s) → {pl_path}")
    print()

    if not any(
        any(v for k, v in tags.items() if k in ("energy", "style", "components", "situation"))
        for tags in result.values()
    ):
        print("ℹ️  No My Tag values found in the XML.")
        print("   Rekordbox's built-in My Tag system is NOT included in the XML export.")
        print("   Tags in TagSync are meant to be assigned directly on your iPhone.")
        print("   BPM, star rating, and musical key HAVE been imported.")
        print("   Run with --debug to inspect each track's XML fields.")
        print()

    print("Next steps:")
    print("  1. Connect your iPhone to your Mac")
    print("  2. Open Finder > your iPhone > Files > TagSync")
    print(f"  3. Drag '{out_path.name}' and '{pl_path.name}' into the TagSync folder")
    print("  4. Relaunch TagSync — BPM, rating, key and playlists will be imported")


if __name__ == "__main__":
    main()
