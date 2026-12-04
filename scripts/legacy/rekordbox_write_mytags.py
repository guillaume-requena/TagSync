#!/usr/bin/env python3
"""
rekordbox_write_mytags.py
--------------------------
Reads the TagSync CSV export and writes tags directly into Rekordbox's
My Tag system — no XML round-trip, no Comments field hack.

What it does:
  1. Reads all existing My Tag values from the Rekordbox database
  2. Creates any new tag values found in the CSV that don't exist yet in Rekordbox
  3. Matches tracks by Title + Artist to Rekordbox ContentID
  4. Assigns My Tags to tracks (replaces existing assignments for updated tracks)

⚠️  IMPORTANT: Close Rekordbox before running this script.
               Writing while Rekordbox is open risks database corruption.

Usage:
    python3 rekordbox_write_mytags.py --csv data/tagsync_export.csv
    python3 rekordbox_write_mytags.py --csv data/tagsync_export.csv --dry-run
"""

import argparse
import csv
import json
import uuid
import datetime
from pathlib import Path

try:
    from pyrekordbox import Rekordbox6Database
    from pyrekordbox.db6.tables import DjmdMyTag, DjmdSongMyTag
except ImportError:
    raise SystemExit("[Error] pyrekordbox not installed. Run: python3 -m pip install pyrekordbox")


# TagSync category name → Rekordbox My Tag category name (they match)
CATEGORIES = ["Energy", "Style", "Components", "Situation"]


def now():
    return datetime.datetime.now()


def make_uuid():
    return str(uuid.uuid4())


def load_csv(csv_path: Path) -> list[dict]:
    with open(csv_path, newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def build_content_map(db) -> dict[tuple, str]:
    """title.lower(), artist.lower() → ContentID"""
    result = {}
    for c in db.get_content():
        title  = (c.Title       or "").strip().lower()
        artist = (c.ArtistName  or "").strip().lower()
        if title:
            result[(title, artist)] = c.ID
    return result


def ensure_tag_value(db, name: str, category_id: str, dry_run: bool) -> str:
    """Return existing ID for a My Tag value, or create it and return the new ID."""
    tags = list(db.get_my_tag())
    existing = next((t for t in tags if t.Name == name and t.ParentID == category_id), None)
    if existing:
        return existing.ID

    # Generate a stable-ish numeric ID (Rekordbox uses large integers)
    import hashlib
    new_id = str(int(hashlib.md5(f"{category_id}:{name}".encode()).hexdigest()[:8], 16))

    if dry_run:
        print(f"  [DRY] Would create My Tag value: [{category_id}] '{name}' (id={new_id})")
        return new_id

    seq = max((t.Seq for t in tags if t.ParentID == category_id), default=0) + 1
    entry = DjmdMyTag(
        ID=new_id,
        Seq=seq,
        Name=name,
        Attribute=0,
        ParentID=category_id,
        UUID=make_uuid(),
        rb_data_status=0,
        rb_local_data_status=0,
        rb_local_deleted=0,
        rb_local_synced=0,
        usn=None,
        rb_local_usn=0,
        created_at=now(),
        updated_at=now(),
    )
    db.session.add(entry)
    db.session.flush()
    print(f"  [CREATE] My Tag value: '{name}' under category ID {category_id}")
    return new_id


def main():
    parser = argparse.ArgumentParser(
        description="Write TagSync tags directly into Rekordbox My Tags"
    )
    parser.add_argument("--csv", default="data/tagsync_export.csv")
    parser.add_argument("--dry-run", action="store_true",
                        help="Preview changes without touching the database")
    args = parser.parse_args()

    csv_path = Path(args.csv)
    if not csv_path.exists():
        raise SystemExit(f"[Error] File not found: {csv_path}")

    print("Opening Rekordbox database…")
    db = Rekordbox6Database()

    # ── Build lookup maps ─────────────────────────────────────────────────────

    rb_tags     = list(db.get_my_tag())
    cat_map     = {t.Name: t.ID for t in rb_tags if t.ParentID == "root"}  # name → ID
    val_map     = {(t.ParentID, t.Name): t.ID for t in rb_tags if t.ParentID != "root"}
    content_map = build_content_map(db)

    print(f"Loaded {len(content_map)} tracks and {len(val_map)} My Tag values from Rekordbox")

    # Existing song→tag assignments (ContentID → set of MyTagIDs)
    existing_assignments: dict[str, set[str]] = {}
    for s in db.get_my_tag_songs():
        existing_assignments.setdefault(s.ContentID, set()).add(s.MyTagID)

    rows = load_csv(csv_path)
    print(f"Loaded {len(rows)} rows from {csv_path.name}\n")

    created_tags  = 0
    assigned_tags = 0
    skipped       = 0
    not_found     = 0

    for row in rows:
        title  = (row.get("Title")  or "").strip()
        artist = (row.get("Artist") or "").strip()
        if not title:
            continue

        # Collect all tag values from this row
        tag_ids_wanted: set[str] = set()
        for cat_name in CATEGORIES:
            cat_id = cat_map.get(cat_name)
            if not cat_id:
                continue
            raw = (row.get(cat_name) or "").strip()
            if not raw:
                continue
            for val in raw.split(";"):
                val = val.strip()
                if not val:
                    continue
                key = (cat_id, val)
                if key not in val_map:
                    # New tag value — create it
                    new_id = ensure_tag_value(db, val, cat_id, args.dry_run)
                    val_map[key] = new_id
                    created_tags += 1
                tag_ids_wanted.add(val_map[key])

        if not tag_ids_wanted:
            skipped += 1
            continue

        # Match track in Rekordbox
        content_id = content_map.get((title.lower(), artist.lower()))
        if not content_id:
            print(f"  [NOT FOUND] {title} — {artist}")
            not_found += 1
            continue

        # Determine which assignments to add (don't duplicate existing ones)
        already = existing_assignments.get(content_id, set())
        to_add  = tag_ids_wanted - already

        if not to_add:
            continue

        if args.dry_run:
            tag_names = {v: k[1] for k, v in val_map.items()}
            names = [tag_names.get(tid, tid) for tid in to_add]
            print(f"  [DRY] {title} — {artist}: would assign {names}")
            assigned_tags += len(to_add)
            continue

        for tag_id in to_add:
            entry = DjmdSongMyTag(
                ID=make_uuid(),
                MyTagID=tag_id,
                ContentID=content_id,
                TrackNo=None,
                UUID=make_uuid(),
                rb_data_status=0,
                rb_local_data_status=0,
                rb_local_deleted=0,
                rb_local_synced=0,
                usn=None,
                rb_local_usn=0,
                created_at=now(),
                updated_at=now(),
            )
            db.session.add(entry)
            existing_assignments.setdefault(content_id, set()).add(tag_id)
            assigned_tags += 1

    # ── Commit ────────────────────────────────────────────────────────────────

    if not args.dry_run:
        db.commit()
        print(f"\n✓ Committed to Rekordbox database.")
    else:
        print(f"\n(Dry run — nothing written)")

    print(f"\nSummary:")
    print(f"  New My Tag values created : {created_tags}")
    print(f"  Tag assignments added      : {assigned_tags}")
    print(f"  Tracks with no tags        : {skipped}")
    print(f"  Tracks not found in RB     : {not_found}")
    print(f"\nReopen Rekordbox — your My Tags will be there.")

    # Write a marker file so TagSync can flip phone-only tags to Rekordbox state.
    # Contains every My Tag value name that now exists in the Rekordbox DB.
    if not args.dry_run:
        synced_tag_names = sorted({name for (_, name) in val_map.keys()})
        marker_path = csv_path.parent / "tagsync_rb_synced.json"
        with open(marker_path, "w", encoding="utf-8") as f:
            json.dump({"synced_tags": synced_tag_names}, f, indent=2, ensure_ascii=False)
        print(f"\n✓ Wrote {marker_path.name} ({len(synced_tag_names)} tag values)")
        print("  Copy this file to iPhone via Finder → TagSync, then relaunch the app.")
        print("  Tags that were 'iPhone only' will now show the 'RB' badge.")


if __name__ == "__main__":
    main()
