#!/usr/bin/env python3
"""
tagsync_to_itunes.py
--------------------
Reads the TagSync CSV export and writes tags back into Music.app
(Comments field + star rating) so Rekordbox can pick them up via:

    Rekordbox → select tracks → right-click → Get Track Info from iTunes/Apple Music

Usage:
    1. In TagSync app → export icon → "Share CSV via AirDrop / Files" → AirDrop to Mac
    2. Run: python3 tagsync_to_itunes.py --csv tagsync_export.csv
    3. In Rekordbox: select all tracks → right-click → Get Track Info from iTunes/Apple Music

Comment format written to Music.app (Rekordbox My Tag style):
    /* High-mid / Melancholic / Joyful / Epic */
"""

import argparse
import csv
import subprocess
import sys
from pathlib import Path


# ── Helpers ───────────────────────────────────────────────────────────────────

def escape_as(s: str) -> str:
    """Escape a string for use inside an AppleScript double-quoted literal."""
    return s.replace("\\", "\\\\").replace('"', '\\"')


def build_comment(row: dict) -> str:
    """Flatten all tag categories into Rekordbox My Tag format: /* tag1 / tag2 / tag3 */"""
    tags = []
    for field in ("Energy", "Style", "Components", "Situation"):
        val = (row.get(field) or "").strip()
        if val:
            tags.extend([t.strip() for t in val.split(";") if t.strip()])
    if not tags:
        return ""
    return "/* " + " / ".join(tags) + " */"


def stars_to_itunes(stars_str: str) -> int:
    """Convert 1-5 star string to Music.app rating (0-100)."""
    try:
        s = int(stars_str or "0")
        return max(0, min(5, s)) * 20
    except ValueError:
        return 0


# ── Build a single AppleScript that updates everything in one pass ────────────

def build_applescript(updates: list) -> str:
    """
    One 'tell application Music' block containing a 'whose' lookup + update
    for every track.  A single osascript call avoids per-track startup overhead.
    """
    lines = ['tell application "Music"']
    for title, artist, comment, rating in updates:
        t = escape_as(title)
        a = escape_as(artist)
        c = escape_as(comment)
        lines.append(f'''\
    set _tracks to (every track of library playlist 1 whose name is "{t}" and artist is "{a}")
    if (count of _tracks) > 0 then
        set comment of (item 1 of _tracks) to "{c}"
        set rating of (item 1 of _tracks) to {rating}
    end if''')
    lines.append("end tell")
    return "\n".join(lines)


# ── Main ──────────────────────────────────────────────────────────────────────

def main() -> None:
    parser = argparse.ArgumentParser(
        description="Write TagSync tags → Music.app Comments + Rating"
    )
    parser.add_argument("--csv", required=True, help="Path to tagsync_export.csv")
    parser.add_argument(
        "--dry-run", action="store_true",
        help="Print what would be written without touching Music.app"
    )
    args = parser.parse_args()

    csv_path = Path(args.csv)
    if not csv_path.exists():
        sys.exit(f"[Error] File not found: {csv_path}")

    with open(csv_path, newline="", encoding="utf-8-sig") as f:
        rows = list(csv.DictReader(f))

    print(f"[CSV] Loaded {len(rows)} rows from {csv_path.name}")

    updates = []   # (title, artist, comment, itunes_rating)
    skipped = 0

    for row in rows:
        title  = (row.get("Title")  or "").strip()
        artist = (row.get("Artist") or "").strip()
        if not title:
            continue

        comment = build_comment(row)
        rating  = stars_to_itunes(row.get("MyRating") or "0")

        if not comment and rating == 0:
            skipped += 1
            continue  # nothing to write for this track

        updates.append((title, artist, comment, rating))

    if not updates:
        print("[Info] No tracks with tags or ratings to export. Done.")
        return

    print(f"[Info] {len(updates)} tracks to update, {skipped} skipped (no tags/rating)")

    if args.dry_run:
        print("\n── Dry run — would write: ──────────────────────────────────────")
        for title, artist, comment, rating in updates:
            stars = rating // 20
            print(f"  {'★' * stars}{'☆' * (5 - stars)}  {title} — {artist}")
            if comment:
                print(f"       Comment: {comment}")
        return

    print("[Music] Running AppleScript… (may take a minute for large libraries)")
    script = build_applescript(updates)

    result = subprocess.run(
        ["osascript"],
        input=script,
        capture_output=True,
        text=True,
    )

    if result.returncode != 0:
        print(f"[Error] AppleScript failed:\n{result.stderr.strip()}", file=sys.stderr)
        sys.exit(1)

    print(f"[Done] Updated {len(updates)} tracks in Music.app.")
    print()
    print("Next step in Rekordbox:")
    print("  Select all tracks → right-click → Get Track Info from iTunes/Apple Music")


if __name__ == "__main__":
    main()
