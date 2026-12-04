#!/usr/bin/env python3
"""
tagsync_to_itunes.py
--------------------
Reads the TagSync CSV export and writes tags back into Music.app:
  • Comments   — Rekordbox My Tag format: /* High-mid / Melancholic / Epic */
  • Star rating — MyRating column (1-5 stars → Music.app 0-100 scale)
  • Genre       — Genre column (only written when non-empty, i.e. overridden on iPhone)
  • Label       — Written as TPUB (ID3) / Publisher (M4A) directly into the audio file
                  Requires --xml to resolve Title+Artist → file path.
                  Requires: pip install mutagen

Usage:
    1. In TagSync app → export icon → "Share CSV via AirDrop / Files" → AirDrop to Mac
       Save as data/tagsync_export.csv
    2. Run: python3 tagsync_to_itunes.py --csv data/tagsync_export.csv --xml data/rekordbox.xml
    3. In Rekordbox: select all tracks → right-click → Get Track Info from iTunes/Apple Music

Comment format written to Music.app (Rekordbox My Tag style):
    /* High-mid / Melancholic / Joyful / Epic */
"""

import argparse
import csv
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote
from xml.etree import ElementTree as ET

try:
    from mutagen.id3 import ID3, TPUB, error as ID3Error
    from mutagen.mp4 import MP4
    MUTAGEN_AVAILABLE = True
except ImportError:
    MUTAGEN_AVAILABLE = False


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


# ── Rekordbox XML: build (title_lower, artist_lower) → file path ──────────────

def build_path_map(xml_path: Path) -> dict:
    """
    Parse rekordbox.xml and return a dict mapping
    (title.lower(), artist.lower()) → local file path string.
    """
    try:
        tree = ET.parse(xml_path)
    except Exception as e:
        print(f"[Warning] Could not parse {xml_path}: {e}")
        return {}

    path_map = {}
    for track in tree.iter("TRACK"):
        title    = (track.get("Name")   or "").strip()
        artist   = (track.get("Artist") or "").strip()
        location = (track.get("Location") or "").strip()
        if not title or not location:
            continue
        # Rekordbox stores paths as file://localhost/... or file:///...
        local = location
        for prefix in ("file://localhost", "file://"):
            if local.startswith(prefix):
                local = local[len(prefix):]
                break
        local = unquote(local)
        key = (title.lower(), artist.lower())
        path_map[key] = local

    print(f"[XML] Loaded {len(path_map)} track paths from {xml_path.name}")
    return path_map


# ── Write TPUB / Publisher to audio file ─────────────────────────────────────

def write_label_to_file(file_path: str, label: str, dry_run: bool) -> bool:
    """
    Write the label string as TPUB (MP3) or Publisher freeform tag (M4A/AAC).
    Returns True on success.
    """
    p = Path(file_path)
    if not p.exists():
        print(f"  [Label] File not found: {file_path}")
        return False

    ext = p.suffix.lower()

    if dry_run:
        print(f"  [Label] Would write TPUB='{label}' → {p.name}")
        return True

    try:
        if ext == ".mp3":
            tags = ID3(file_path)
            tags["TPUB"] = TPUB(encoding=3, text=label)
            tags.save(file_path)
            return True
        elif ext in (".m4a", ".aac", ".mp4"):
            tags = MP4(file_path)
            # iTunes/Music.app freeform publisher atom
            tags["----:com.apple.iTunes:Publisher"] = [label.encode("utf-8")]
            tags.save()
            return True
        else:
            print(f"  [Label] Unsupported format '{ext}' for {p.name} — skipping")
            return False
    except Exception as e:
        print(f"  [Label] Error writing to {p.name}: {e}")
        return False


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
        description="Write TagSync tags → Music.app (Comments, Rating, Genre) + Label → audio file (TPUB)"
    )
    parser.add_argument("--csv", default="data/tagsync_export.csv",
                        help="Path to tagsync_export.csv (default: data/tagsync_export.csv)")
    parser.add_argument("--xml", default="data/rekordbox.xml",
                        help="Path to rekordbox.xml — used to resolve file paths for label writing "
                             "(default: data/rekordbox.xml)")
    parser.add_argument("--dry-run", action="store_true",
                        help="Print what would be written without touching any files")
    args = parser.parse_args()

    csv_path = Path(args.csv)
    if not csv_path.exists():
        sys.exit(f"[Error] File not found: {csv_path}")

    with open(csv_path, newline="", encoding="utf-8-sig") as f:
        rows = list(csv.DictReader(f))

    print(f"[CSV] Loaded {len(rows)} rows from {csv_path.name}")

    # Build file-path map from Rekordbox XML (needed for label writing)
    xml_path = Path(args.xml)
    path_map = build_path_map(xml_path) if xml_path.exists() else {}
    if not xml_path.exists():
        print(f"[Warning] {args.xml} not found — label (TPUB) writing will be skipped")

    updates      = []   # for AppleScript (comment / rating / genre)
    label_writes = []   # for mutagen (TPUB)
    skipped      = 0

    for row in rows:
        title  = (row.get("Title")  or "").strip()
        artist = (row.get("Artist") or "").strip()
        if not title:
            continue

        comment = build_comment(row)
        rating  = stars_to_itunes(row.get("MyRating") or "0")
        genre   = (row.get("Genre") or "").strip()
        label   = (row.get("Label") or "").strip()

        has_comment = bool(comment)
        has_rating  = rating > 0
        has_genre   = bool(genre)
        has_label   = bool(label)

        if not has_comment and not has_rating and not has_genre and not has_label:
            skipped += 1
            continue

        if has_comment or has_rating or has_genre:
            updates.append({
                "title":   title,
                "artist":  artist,
                "comment": comment if has_comment else None,
                "rating":  rating  if has_rating  else None,
                "genre":   genre   if has_genre   else None,
            })

        if has_label and path_map:
            key = (title.lower(), artist.lower())
            file_path = path_map.get(key)
            if file_path:
                label_writes.append({"file_path": file_path, "label": label,
                                     "title": title, "artist": artist})
            else:
                print(f"[Label] No file path found for: {title} — {artist}")

    print(f"[Info] {len(updates)} tracks to update in Music.app, "
          f"{len(label_writes)} labels to write to files, "
          f"{skipped} skipped (nothing to write)")

    # ── Dry run preview ───────────────────────────────────────────────────────
    if args.dry_run:
        print("\n── Dry run — would write: ──────────────────────────────────────")
        for u in updates:
            stars = (u["rating"] or 0) // 20
            print(f"  {'★' * stars}{'☆' * (5 - stars)}  {u['title']} — {u['artist']}")
            if u["comment"]:
                print(f"       Comment : {u['comment']}")
            if u["genre"]:
                print(f"       Genre   : {u['genre']}")
        for lw in label_writes:
            print(f"  [Label] '{lw['label']}' → {lw['title']} — {lw['artist']}")
        return

    # ── AppleScript pass (comment / rating / genre → Music.app) ──────────────
    if updates:
        print("[Music] Running AppleScript… (may take a minute for large libraries)")
        script = build_applescript(updates)
        result = subprocess.run(["osascript"], input=script, capture_output=True, text=True)
        if result.returncode != 0:
            print(f"[Error] AppleScript failed:\n{result.stderr.strip()}", file=sys.stderr)
            sys.exit(1)
        print(f"[Music] Updated {len(updates)} tracks in Music.app.")

    # ── Mutagen pass (label → TPUB in audio file) ────────────────────────────
    if label_writes:
        if not MUTAGEN_AVAILABLE:
            print("\n[Warning] mutagen not installed — label writing skipped.")
            print("          Run: pip install mutagen")
        else:
            print(f"[Label] Writing TPUB to {len(label_writes)} file(s)…")
            ok = sum(
                write_label_to_file(lw["file_path"], lw["label"], dry_run=False)
                for lw in label_writes
            )
            print(f"[Label] Done — {ok}/{len(label_writes)} files updated.")

    if updates or label_writes:
        print()
        print("Next step in Rekordbox:")
        print("  Select all tracks → right-click → Get Track Info from iTunes/Apple Music")


if __name__ == "__main__":
    main()
