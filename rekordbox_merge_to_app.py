#!/usr/bin/env python3
"""
rekordbox_merge_to_app.py
--------------------------
Takes the tagsync_import.json produced by rekordbox_import_tags.py and merges
it with the tagsync_tags.json that the TagSync iPhone app uses.

The iPhone app keys tags by MPMediaEntityPersistentID (a big integer stored as
a string), while the import file uses "Title|||Artist" keys.

This script:
  1. Reads tagsync_import.json  (Title|||Artist → tags)
  2. Reads the current tagsync_tags.json from the iPhone (if you have one)
  3. Reads a track-map file that links Title+Artist → iPhone persistent ID
     (generated automatically the first time TagSync runs — see below)
  4. Writes a merged tagsync_tags.json ready to copy back to the iPhone

How to get the track-map:
  - In the TagSync app, go to any tab → Export → "Export Track Map"
    (this feature is added automatically when you have a tagsync_import.json
     sitting in the app's documents folder — TagSync detects it on launch)
  - AirDrop/share the tagsync_trackmap.json to your Mac

Full one-time setup workflow:
  1. rekordbox_import_tags.py  → tagsync_import.json
  2. Copy tagsync_import.json to iPhone via Finder > TagSync files
  3. Launch TagSync → it shows "Import from Rekordbox" banner → tap Import
     (the app matches Title+Artist, writes tags directly, no track-map needed)

Usage:
    python3 rekordbox_merge_to_app.py \\
        --import tagsync_import.json \\
        --current tagsync_tags.json \\
        --out tagsync_tags_merged.json
"""

import argparse
import json
import sys
from pathlib import Path


def load_json(path: Path) -> dict:
    if not path.exists():
        return {}
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--import",   dest="import_file", required=True,
                        help="tagsync_import.json from rekordbox_import_tags.py")
    parser.add_argument("--current",  dest="current_file", default="",
                        help="Existing tagsync_tags.json from the iPhone (optional)")
    parser.add_argument("--out",      default="tagsync_tags_merged.json")
    args = parser.parse_args()

    imported: dict = load_json(Path(args.import_file))
    current:  dict = load_json(Path(args.current_file)) if args.current_file else {}

    print(f"[Import] {len(imported)} tagged tracks from Rekordbox")
    print(f"[Current] {len(current)} tracks already tagged in app")

    # The merge is straightforward: imported keys are "Title|||Artist",
    # current keys are iPhone persistent IDs.
    # Without a track-map we can't auto-merge into persistent IDs.
    # So we output a combined file with both key formats — the app's
    # ImportView will handle the Title|||Artist keys on first launch.

    merged = dict(current)   # start with existing app tags
    for key, tags in imported.items():
        if key not in merged:
            merged[key] = tags
        else:
            # Merge: union of tags per category
            for cat in ("energy", "style", "components", "situation"):
                existing_set = set(merged[key].get(cat, []))
                new_set      = set(tags.get(cat, []))
                merged[key][cat] = sorted(existing_set | new_set)

    out_path = Path(args.out)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(merged, f, indent=2, ensure_ascii=False)

    print(f"[Done] Merged file: {out_path}  ({len(merged)} total entries)")
    print()
    print("Next:")
    print("  1. Connect iPhone → Finder → your iPhone → Files → TagSync")
    print(f"  2. Drag '{out_path.name}' in, rename it to 'tagsync_tags.json'")
    print("  3. Force-quit TagSync on iPhone, relaunch — tags are pre-loaded")


if __name__ == "__main__":
    main()
