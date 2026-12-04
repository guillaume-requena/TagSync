#!/usr/bin/env python3
"""
rekordbox_sync.py
-----------------
Reads the TagSync CSV export from your iPhone and writes the tags into your
Rekordbox XML library file as Comments or as custom Genre/Grouping fields.

Usage:
    python3 rekordbox_sync.py --csv tagsync_export.csv --xml rekordbox.xml --out rekordbox_tagged.xml

Then in Rekordbox: File > Import Library > rekordbox_tagged.xml
(or replace your existing library XML if you're comfortable doing so)

How to get your Rekordbox XML:
    Rekordbox > Preferences > Advanced > rekordbox xml > export
"""

import argparse
import csv
import shutil
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

ET.register_namespace("", "http://www.w3.org/1999/xhtml")


def build_tag_comment(row: dict) -> str:
    """Collapse all tags into a single readable comment string."""
    parts = []
    for field in ("Energy", "Style", "Components", "Situation"):
        value = row.get(field, "").strip()
        if value:
            parts.append(f"[{field}] {value}")
    return "  |  ".join(parts)


def stars_to_rekordbox(star_str: str) -> str:
    """Convert 1-5 star string → Rekordbox 0-255 rating."""
    try:
        stars = int(star_str)
        return str(stars * 51) if 1 <= stars <= 5 else "0"
    except (ValueError, TypeError):
        return "0"


def normalize(s: str) -> str:
    return s.strip().lower()


def load_csv(csv_path: Path) -> dict:
    """Returns {(title_lower, artist_lower): row_dict}"""
    data = {}
    with open(csv_path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        for row in reader:
            key = (normalize(row["Title"]), normalize(row["Artist"]))
            data[key] = row
    print(f"[CSV] Loaded {len(data)} tagged tracks.")
    return data


def patch_xml(xml_path: Path, out_path: Path, csv_data: dict, field: str) -> None:
    tree = ET.parse(xml_path)
    root = tree.getroot()

    matched = 0
    unmatched = []

    for track in root.iter("TRACK"):
        title  = normalize(track.get("Name", ""))
        artist = normalize(track.get("Artist", ""))
        key = (title, artist)

        if key in csv_data:
            row = csv_data[key]
            comment = build_tag_comment(row)
            if field == "Comments":
                track.set("Comments", comment)
            elif field == "Genre":
                existing = track.get("Genre", "")
                track.set("Genre", f"{existing} | {comment}".lstrip(" | "))

            # Write rating: prefer MyRating, fall back to LibraryRating
            my_rating  = row.get("MyRating", "").strip()
            lib_rating = row.get("LibraryRating", "").strip()
            rating_src = my_rating or lib_rating
            if rating_src:
                track.set("Rating", stars_to_rekordbox(rating_src))

            matched += 1
        else:
            name = track.get("Name", "")
            if name:
                unmatched.append(f"  - {name} / {track.get('Artist','')}")

    tree.write(out_path, encoding="utf-8", xml_declaration=True)

    print(f"\n[Done] {matched} tracks updated in {out_path}")
    if unmatched:
        print(f"[Unmatched] {len(unmatched)} tracks not found in CSV:")
        for line in unmatched[:20]:
            print(line)
        if len(unmatched) > 20:
            print(f"  ... and {len(unmatched) - 20} more")


def main():
    parser = argparse.ArgumentParser(description="Sync TagSync tags into Rekordbox XML")
    parser.add_argument("--csv", required=True, help="Path to tagsync_export.csv")
    parser.add_argument("--xml", required=True, help="Path to your Rekordbox XML library")
    parser.add_argument("--out", required=True, help="Output XML path (safe to write)")
    parser.add_argument("--field", default="Comments",
                        choices=["Comments", "Genre"],
                        help="Which Rekordbox field to write tags into (default: Comments)")
    args = parser.parse_args()

    csv_path = Path(args.csv)
    xml_path = Path(args.xml)
    out_path = Path(args.out)

    if not csv_path.exists():
        sys.exit(f"CSV not found: {csv_path}")
    if not xml_path.exists():
        sys.exit(f"Rekordbox XML not found: {xml_path}")

    # Safety: never overwrite the original
    if out_path.resolve() == xml_path.resolve():
        sys.exit("--out must be a different path from --xml to avoid overwriting the original.")

    csv_data = load_csv(csv_path)
    patch_xml(xml_path, out_path, csv_data, field=args.field)


if __name__ == "__main__":
    main()
