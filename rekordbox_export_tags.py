#!/usr/bin/env python3
"""
rekordbox_export_tags.py
------------------------
Reads tagsync_tags.json (exported from your iPhone via Finder) and writes
the active tags back into each audio file's Comments field in the format
Rekordbox expects for My Tag sync:

    /* Low / Slow / Housy / Synth */

Rekordbox will pick these up on next library scan and reflect them as My Tags.

Usage:
    python3 rekordbox_export_tags.py \\
        --tags  tagsync_tags.json \\
        --xml   rekordbox.xml

Steps:
    1. On iPhone: Finder > your iPhone > Files > TagSync > copy tagsync_tags.json to Mac
    2. Run this script (same folder as rekordbox.xml)
    3. Open Rekordbox and let it re-analyse / reimport the updated files
"""

import argparse
import json
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

try:
    from mutagen.id3 import ID3, COMM
    from mutagen.mp4 import MP4
    from mutagen.flac import FLAC
except ImportError:
    sys.exit("[Error] mutagen not installed. Run: pip3 install mutagen")


def format_comment(tags: list[str]) -> str:
    """Format tags as Rekordbox My Tag comment: /* Low / Slow / Housy */"""
    if not tags:
        return ""
    return "/* " + " / ".join(tags) + " */"


def write_comment(path: str, comment: str) -> bool:
    ext = path.lower().rsplit(".", 1)[-1]
    try:
        if ext == "mp3":
            t = ID3(path)
            t.delall("COMM")
            if comment:
                t.add(COMM(encoding=3, lang="eng", desc="", text=comment))
            t.save(path)
        elif ext in ("m4a", "aac", "mp4"):
            t = MP4(path)
            if comment:
                t["©cmt"] = [comment]
            elif "©cmt" in t:
                del t["©cmt"]
            t.save()
        elif ext == "flac":
            t = FLAC(path)
            if comment:
                t["comment"] = [comment]
            elif "comment" in t:
                del t["comment"]
            t.save()
        else:
            return False
        return True
    except Exception as e:
        print(f"  [warn] {Path(path).name}: {e}")
        return False


def main() -> None:
    parser = argparse.ArgumentParser(description="Export TagSync tags → audio file Comments")
    parser.add_argument("--tags", default="tagsync_tags.json",
                        help="tagsync_tags.json from iPhone (default: tagsync_tags.json)")
    parser.add_argument("--xml",  required=True,
                        help="rekordbox.xml (for track path lookup)")
    parser.add_argument("--dry-run", action="store_true",
                        help="Show what would be written without modifying files")
    args = parser.parse_args()

    # Load TagSync database
    tags_path = Path(args.tags)
    if not tags_path.exists():
        sys.exit(f"[Error] Not found: {tags_path}")
    with open(tags_path, encoding="utf-8") as f:
        tag_db: dict = json.load(f)

    # Load Rekordbox XML to get file paths
    xml_path = Path(args.xml)
    if not xml_path.exists():
        sys.exit(f"[Error] Not found: {xml_path}")
    tree = ET.parse(xml_path)
    root = tree.getroot()

    # Build trackID → {title, artist, location} map
    track_info: dict[str, dict] = {}
    for track in root.iter("TRACK"):
        tid      = track.get("TrackID", "")
        title    = (track.get("Name")   or "").strip()
        artist   = (track.get("Artist") or "").strip()
        location = track.get("Location", "")
        if tid and title:
            track_info[f"{title}|||{artist}"] = {"location": location}

    updated = 0
    skipped = 0
    not_found = 0

    for track_key, t in tag_db.items():
        # Compute active tags (all categories, preserving order)
        active: list[str] = []
        for cat in ("energy", "style", "components", "situation"):
            active.extend(sorted(t.get(cat, [])))

        comment = format_comment(active)

        # Look up file path
        info = track_info.get(track_key)
        if not info:
            not_found += 1
            continue

        location = info["location"]
        # Convert file:// URL to local path
        if location.startswith("file://localhost"):
            path = location[len("file://localhost"):]
        elif location.startswith("file://"):
            path = location[len("file://"):]
        else:
            skipped += 1
            continue

        # URL-decode
        from urllib.parse import unquote
        path = unquote(path)

        if not Path(path).exists():
            skipped += 1
            continue

        if args.dry_run:
            print(f"  WOULD WRITE: {Path(path).name}")
            print(f"    Comment: {comment!r}")
        else:
            if write_comment(path, comment):
                updated += 1

    print(f"\n{'[DRY RUN] ' if args.dry_run else ''}Done:")
    print(f"  Updated:   {updated}")
    print(f"  Not found: {not_found} (title/artist not in XML)")
    print(f"  Skipped:   {skipped} (cloud/non-local tracks)")
    if not args.dry_run:
        print("\nNow open Rekordbox → it will pick up the updated Comments as My Tags.")


if __name__ == "__main__":
    main()
