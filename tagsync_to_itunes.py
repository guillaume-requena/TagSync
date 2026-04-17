#!/usr/bin/env python3
"""
tagsync_to_itunes.py
--------------------
Reads the TagSync CSV export and writes tags back into Music.app:
  • Comments   — Rekordbox My Tag format: /* High-mid / Melancholic / Epic */
  • Star rating — MyRating column (1-5 stars → Music.app 0-100 scale)
  • Genre       — Genre column (only written when non-empty, i.e. overridden on iPhone)

Usage:
    1. In TagSync app → export icon → "Share CSV via AirDrop / Files" → AirDrop to Mac
    2. Run: python3 tagsync_to_itunes.py --csv data/tagsync_export.csv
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
    One 'tell application Music' block containing a lookup + update for every
    track. A single osascript call avoids per-track startup overhead.
    Each update is a dict with keys: title, artist, comment, rating, genre.
    Only non-empty/non-zero fields are written.
    """
    lines = ['tell application "Music"']
    for u in updates:
        t = escape_as(u["title"])
        a = escape_as(u["artist"])
        lines.append(
            f'    set _tracks to (every track of library playlist 1 '
            f'whose name is "{t}" and artist is "{a}")'
        )
        lines.append(f'    if (count of _tracks) > 0 then')
        lines.append(f'        set _t to item 1 of _tracks')
        if u["comment"] is not None:
            c = escape_as(u["comment"])
            lines.append(f'        set comment of _t to "{c}"')
        if u["rating"] is not None:
            lines.append(f'        set rating of _t to {u["rating"]}')
        if u["genre"]:
            g = escape_as(u["genre"])
            lines.append(f'        set genre of _t to "{g}"')
        lines.append(f'    end if')
    lines.append("end tell")
    return "\n".join(lines)


# ── Main ──────────────────────────────────────────────────────────────────────

def main() -> None:
    parser = argparse.ArgumentParser(
        description="Write TagSync tags → Music.app (Comments, Rating, Genre)"
    )
    parser.add_argument("--csv", default="data/tagsync_export.csv",
                        help="Path to tagsync_export.csv (default: data/tagsync_export.csv)")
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

    updates = []
    skipped = 0

    for row in rows:
        title  = (row.get("Title")  or "").strip()
        artist = (row.get("Artist") or "").strip()
        if not title:
            continue

        comment = build_comment(row)
        rating  = stars_to_itunes(row.get("MyRating") or "0")
        genre   = (row.get("Genre") or "").strip()

        has_comment = bool(comment)
        has_rating  = rating > 0
        has_genre   = bool(genre)

        if not has_comment and not has_rating and not has_genre:
            skipped += 1
            continue

        updates.append({
            "title":   title,
            "artist":  artist,
            "comment": comment if has_comment else None,
            "rating":  rating  if has_rating  else None,
            "genre":   genre   if has_genre   else None,
        })

    if not updates:
        print("[Info] No tracks with tags, ratings, or genre overrides to export. Done.")
        return

    print(f"[Info] {len(updates)} tracks to update, {skipped} skipped (nothing to write)")

    if args.dry_run:
        print("\n── Dry run — would write: ──────────────────────────────────────")
        for u in updates:
            stars = (u["rating"] or 0) // 20
            print(f"  {'★' * stars}{'☆' * (5 - stars)}  {u['title']} — {u['artist']}")
            if u["comment"]:
                print(f"       Comment : {u['comment']}")
            if u["genre"]:
                print(f"       Genre   : {u['genre']}")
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
