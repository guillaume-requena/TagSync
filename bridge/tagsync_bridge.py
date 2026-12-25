#!/usr/bin/env python3
"""
tagsync_bridge.py
-----------------
A small HTTP server that runs on your Mac and lets the TagSync iPhone app sync
with Rekordbox over Wi-Fi — no XML export, no AirDrop, no Finder copy.

    iPhone ──Wi-Fi──▶ tagsync_bridge.py ──pyrekordbox──▶ Rekordbox master.db

Reads   : straight from the Rekordbox database (safe while Rekordbox is open).
Writes  : queued, then applied automatically as soon as Rekordbox is closed.
          A backup of master.db is taken before every write.

Endpoints (all JSON; every endpoint except /status needs the header
`X-TagSync-Token: <token>` — the token is printed at startup and stored in
data/bridge_token.txt):

    GET  /status    rekordboxRunning, pendingChanges, lastApply, trackCount
    GET  /library   {"tags": {...}, "playlists": [...], "myTags": {...}}
                    `tags` / `playlists` use the exact same shapes as
                    tagsync_import.json / tagsync_playlists_import.json
    GET  /changes   the pending queue
    POST /changes   {"changes": [ {title, artist, addTags, removeTags, rating, genre} ]}
                    addTags / removeTags: [{"category": "style", "name": "Dark"}]
                    rating: 0-5, genre: str, label: str (all optional)
    POST /apply     apply the queue now (409 if Rekordbox is open)
    GET  /tracks    every track with its Rekordbox id, file path, tags and metadata,
                    plus playlists with track ids (used by the Mac app)
    POST /playlists {"playlists": [{"name": str, "trackIds": [id, ...]}  |  {"name": str, "delete": true}]}
                    creates / replaces / deletes playlists inside the Rekordbox folder
                    "TagSync" (other playlists are never modified)
    POST /tagdefs   {"op": "add"|"rename"|"merge"|"delete", "category": "style", "name": str, "to": str}
                    | {"op": "section", "category": "style", "to": str}        rename the section
                    | {"op": "assign", "category": "style", "to": rekordboxId} use another My Tag
                    category for it (tag setup in the Mac app; TagSync setting, not in Rekordbox)
                    | {"op": "single", "category": "energy", "on": bool}       one tag per track
    GET  /history   results of past applies
    GET  /trash     {"trash": [{id, title, artist, path?, source, addedAt}]}
    POST /trash     {"add": [{title, artist, path?}]} | {"remove": [id, ...]}
                    The trash: tracks set aside, from the Mac or the phone. Nothing is written
                    to Rekordbox here; only the Mac deletes them for real (POST /changes "delete").

Usage:
    python3 tagsync_bridge.py                     # serve on port 8765
    python3 tagsync_bridge.py --port 9000
    python3 tagsync_bridge.py --db-dir /path/to/copy --data-dir /tmp/x   # test against a copy
"""

from __future__ import annotations

import argparse
import copy
import datetime as dt
import hashlib
import json
import secrets
import shutil
import signal
import socket
import subprocess
import threading
import time
import uuid

from sqlalchemy import inspect as sa_inspect
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

try:
    from pyrekordbox import Rekordbox6Database
    from pyrekordbox.db6.tables import DjmdMyTag, DjmdSongMyTag
    from pyrekordbox.utils import get_rekordbox_pid
except ImportError:
    raise SystemExit("[Error] pyrekordbox not installed. Run: python3 -m pip install pyrekordbox")

from rekordbox_import_tags import normalise_key

VERSION = 1
SCRIPT_DIR = Path(__file__).resolve().parent
DATA_DIR = SCRIPT_DIR / "data"
QUEUE_PATH = DATA_DIR / "bridge_queue.json"
HISTORY_PATH = DATA_DIR / "bridge_history.json"
TOKEN_PATH = DATA_DIR / "bridge_token.txt"
SECTIONS_PATH = DATA_DIR / "tag_sections.json"
LABELS_PATH = DATA_DIR / "labels.json"
TRASH_PATH = DATA_DIR / "trash.json"
BACKUP_DIR = DATA_DIR / "backups"
KEEP_BACKUPS = 10
APPLY_POLL_SECONDS = 10

# Playlists written by TagSync live in this top-level Rekordbox folder; nothing else is touched.
TAGSYNC_FOLDER = "TagSync"

# TagSync section id ↔ default Rekordbox My Tag category name. The setup (Mac app › Réglages ›
# Tags) can point a section at any category; that choice is kept by Rekordbox id in
# SECTIONS_PATH, so renaming a category doesn't break the link.
CATEGORIES = {"energy": "Energy", "style": "Style", "components": "Components", "situation": "Situation"}


def section_ids(my_tags) -> dict[str, str]:
    """TagSync section id → Rekordbox category id: the saved choice, else the default name."""
    roots = {str(t.ID): t.Name for t in my_tags if t.ParentID == "root"}
    saved = read_json(SECTIONS_PATH, {})
    out = {cat: str(saved[cat]) for cat in CATEGORIES if str(saved.get(cat)) in roots}
    by_name = {n.lower(): i for i, n in roots.items() if i not in out.values()}
    for cat, name in CATEGORIES.items():
        if cat not in out and name.lower() in by_name:
            out[cat] = by_name[name.lower()]
    return out


def single_sections() -> list[str]:
    """Sections that take one tag per track (chosen in the Mac app; Energy by default)."""
    saved = read_json(SECTIONS_PATH, {}).get("single")
    return saved if isinstance(saved, list) else ["energy"]


def save_sections(**values) -> None:
    """Update tag_sections.json; a None value removes the entry."""
    merged = {**read_json(SECTIONS_PATH, {}), **values}
    write_json(SECTIONS_PATH, {k: v for k, v in merged.items() if v is not None})


def set_data_dir(path: Path) -> None:
    global DATA_DIR, QUEUE_PATH, HISTORY_PATH, TOKEN_PATH, BACKUP_DIR, SECTIONS_PATH, LABELS_PATH, TRASH_PATH
    DATA_DIR = path
    QUEUE_PATH = DATA_DIR / "bridge_queue.json"
    HISTORY_PATH = DATA_DIR / "bridge_history.json"
    TOKEN_PATH = DATA_DIR / "bridge_token.txt"
    SECTIONS_PATH = DATA_DIR / "tag_sections.json"
    LABELS_PATH = DATA_DIR / "labels.json"
    TRASH_PATH = DATA_DIR / "trash.json"
    BACKUP_DIR = DATA_DIR / "backups"


def now() -> dt.datetime:
    return dt.datetime.now()


def iso_now() -> str:
    return now().isoformat(timespec="seconds")


def track_key(title: str, artist: str) -> tuple[str, str]:
    return (title or "").strip().lower(), (artist or "").strip().lower()


def read_json(path: Path, default):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (FileNotFoundError, json.JSONDecodeError):
        return default


def write_json(path: Path, value) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(value, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(path)


def rekordbox_running() -> bool:
    return bool(get_rekordbox_pid())


# ── Library (read) ────────────────────────────────────────────────────────────

class Bridge:
    def __init__(self, db_dir: str | None, music_sync: bool = False):
        self.db_dir = db_dir or ""
        self.music_sync = music_sync
        self.last_activity = time.monotonic()
        self.lock = threading.RLock()
        self._library_cache: dict | None = None
        self._library_mtime: float | None = None
        self.last_apply: dict | None = (read_json(HISTORY_PATH, []) or [None])[-1]

    def open_db(self) -> Rekordbox6Database:
        if not self.db_dir:
            return Rekordbox6Database()
        # pyrekordbox's `db_dir` alone does NOT change which master.db is opened — `path` does.
        path = Path(self.db_dir) / "master.db"
        db = Rekordbox6Database(path=path, db_dir=self.db_dir)
        opened = Path(db.engine.url.database).resolve()
        if opened != path.resolve():
            db.close()
            raise RuntimeError(f"Refusing to continue: asked for {path} but pyrekordbox opened {opened}")
        return db

    def library_id(self) -> str:
        """Stable id of the Rekordbox database in use, so the phone can tell when it is
        talking to a different library (e.g. a test copy vs the real one)."""
        path = str(self.master_db_path().resolve())
        return hashlib.sha1(path.encode("utf-8")).hexdigest()[:12]

    def master_db_path(self) -> Path:
        with self.lock:
            db = self.open_db()
            try:
                return Path(db.engine.url.database)
            finally:
                db.close()

    def library(self) -> dict:
        with self.lock:
            mtime = self.master_db_path().stat().st_mtime
            if self._library_cache is None or mtime != self._library_mtime:
                db = self.open_db()
                try:
                    self._library_cache = build_library(db)
                finally:
                    db.close()
                self._library_mtime = mtime
            lib = with_single(overlay_pending(self._library_cache, self.pending()))
            return {k: v for k, v in lib.items() if k != "tracks"}

    def tracks(self) -> dict:
        """Everything the Mac app needs, with pending changes already applied."""
        with self.lock:
            self.library()  # refresh the cache if master.db changed
            lib = with_single(overlay_pending(self._library_cache, self.pending()))
            tracks = []
            for t in lib["tracks"]:
                entry = lib["tags"].get(f"{t['title']}|||{t['artist']}", {})
                row = {**t, **{k: entry.get(k) for k in
                               ("energy", "style", "components", "situation",
                                "rating", "genre", "label")}}
                if entry.get("album") is not None:
                    row["album"] = entry["album"]
                tracks.append(row)
            return {"tracks": tracks, "playlists": lib["playlists"], "myTags": lib["myTags"],
                    "sections": lib["sections"], "rekordboxCategories": lib["rekordboxCategories"],
                    "renamedTags": lib["renamedTags"], "labels": lib["labels"],
                    "tagsyncFolder": TAGSYNC_FOLDER, "pendingChanges": len(self.pending())}

    def write_artwork(self, track_id: str, image: bytes, album: str = "") -> dict:
        """Add a cover to an MP3 that has none (ID3 APIC). Nothing else in the file changes:
        other tags stay, the audio is not re-encoded. Logged so it can be undone."""
        with self.lock:
            self.library()
            track = next((t for t in self._library_cache["tracks"] if str(t["id"]) == str(track_id)), None)
        if track is None:
            raise BadRequest(f"unknown track {track_id}")
        path = Path(track["path"])
        if path.suffix.lower() != ".mp3" or not path.exists():
            raise BadRequest("only MP3 files present on this Mac can get a cover")
        if image[:3] == b"\xff\xd8\xff":
            mime = "image/jpeg"
        elif image[:8] == b"\x89PNG\r\n\x1a\n":
            mime = "image/png"
        else:
            raise BadRequest("image must be JPEG or PNG")
        if len(image) > 4_000_000:
            raise BadRequest("image too large")

        from mutagen.id3 import APIC
        from mutagen.mp3 import MP3
        with self.lock:
            audio = MP3(str(path))
            length = audio.info.length
            if audio.tags is None:
                audio.add_tags()
            if audio.tags.getall("APIC"):
                raise BadRequest("this file already has a cover")
            version = audio.tags.version[1] if audio.tags.version[1] in (3, 4) else 3
            audio.tags.add(APIC(encoding=3 if version == 4 else 1, mime=mime, type=3,
                                desc="Cover", data=image))
            if album and not audio.tags.getall("TALB"):
                from mutagen.id3 import TALB
                audio.tags.add(TALB(encoding=3 if version == 4 else 1, text=[album]))
            audio.save(v2_version=version)

            check = MP3(str(path))
            ok = bool(check.tags and check.tags.getall("APIC")) and abs(check.info.length - length) < 0.5
            log_path = DATA_DIR / "artwork_log.json"
            log = read_json(log_path, [])
            log.append({"id": str(track_id), "path": str(path), "at": iso_now(), "mime": mime,
                        "bytes": len(image), "id3": f"2.{version}", "verified": ok})
            write_json(log_path, log)
        if not ok:
            raise RuntimeError("cover written but the file check failed — see artwork_log.json")
        return {"written": True, "path": str(path)}

    def sections(self, track_id: str) -> dict:
        """Rekordbox's phrase analysis for one track (intro, break, drop…), with times in seconds."""
        with self.lock:
            cache = self.__dict__.setdefault("_sections_cache", {})
            if track_id in cache:
                return cache[track_id]
            db = self.open_db()
            try:
                content = db.get_content(ID=track_id)
                if content is None:
                    raise BadRequest(f"unknown track {track_id}")
                result = read_sections(db, content)
            finally:
                db.close()
            cache[track_id] = result
            return result

    # ── Queue ────────────────────────────────────────────────────────────────

    def pending(self) -> list[dict]:
        return read_json(QUEUE_PATH, [])

    def enqueue(self, changes: list[dict]) -> list[dict]:
        clean = [validate_change(c) for c in changes]
        with self.lock:
            queue = self.pending()
            for c in clean:
                c["id"] = str(uuid.uuid4())
                c["receivedAt"] = iso_now()
                queue.append(c)
            write_json(QUEUE_PATH, queue)
            return queue

    # ── Conflicts between the phone and the Mac ─────────────────────────────

    _FIELDS = ("rating", "genre", "label", "album")

    @staticmethod
    def _track_key(change: dict) -> str:
        return f"{change['title']}|||{change['artist']}"

    def conflicts(self) -> list[dict]:
        """Same track, same field, different values from the phone and from the Mac."""
        sides: dict[str, dict[str, dict]] = {}
        for c in self.pending():
            if c.get("kind"):
                continue
            side = sides.setdefault(self._track_key(c), {"mac": {}, "phone": {}})[c.get("source", "phone")]
            for f in self._FIELDS:
                if f in c:
                    side[f] = c[f]          # later changes from the same side win
            for verb, field in (("ajouté", "addTags"), ("retiré", "removeTags")):
                for t in c.get(field, []):
                    side[f"tag:{t['category']}:{t['name']}"] = verb
        out = []
        for key, s in sides.items():
            title, artist = key.split("|||", 1)
            for field in sorted(set(s["mac"]) & set(s["phone"])):
                if s["mac"][field] != s["phone"][field]:
                    out.append({"key": key, "title": title, "artist": artist, "field": field,
                                "mac": s["mac"][field], "phone": s["phone"][field]})
        return out

    def resolve_conflict(self, key: str, field: str, keep: str) -> list[dict]:
        """Drops the other side's value for this field, so `keep`'s value goes to Rekordbox."""
        if keep not in ("mac", "phone"):
            raise BadRequest("keep must be 'mac' or 'phone'")
        drop = "phone" if keep == "mac" else "mac"
        with self.lock:
            queue = []
            for c in self.pending():
                if not c.get("kind") and self._track_key(c) == key and c.get("source", "phone") == drop:
                    if field.startswith("tag:"):
                        _, cat, name = field.split(":", 2)
                        for lst in ("addTags", "removeTags"):
                            c[lst] = [t for t in c.get(lst, []) if not (t["category"] == cat and t["name"] == name)]
                    else:
                        c.pop(field, None)
                    if not (c.get("addTags") or c.get("removeTags") or any(f in c for f in self._FIELDS)):
                        continue            # nothing left in this change
                queue.append(c)
            write_json(QUEUE_PATH, queue)
            return self.conflicts()

    def enqueue_playlists(self, ops: list[dict]) -> list[dict]:
        clean = [validate_playlist_op(o) for o in ops]
        with self.lock:
            known = set()
            if self._library_cache is not None:
                known = {t["id"] for t in self._library_cache["tracks"]}
            for o in clean:
                missing = [i for i in o.get("trackIds", []) if known and i not in known]
                if missing:
                    raise BadRequest(f"unknown track id(s) in {o['name']!r}: {missing[:5]}")
            queue = self.pending()
            for o in clean:
                queue = [q for q in queue if not (q.get("kind") == "playlist"
                                                  and q["name"].lower() == o["name"].lower())]
                o["id"] = str(uuid.uuid4())
                o["receivedAt"] = iso_now()
                queue.append(o)
            write_json(QUEUE_PATH, queue)
            return queue

    # ── Tag setup ────────────────────────────────────────────────────────────

    def enqueue_tagdef(self, op) -> list[dict]:
        with self.lock:
            lib = self.library()
            clean = validate_tagdef(op, lib["sections"], lib["myTags"])
            clean.update(id=str(uuid.uuid4()), receivedAt=iso_now())
            queue = self.pending() + [clean]
            write_json(QUEUE_PATH, queue)
            return queue

    def assign_section(self, cat: str, rekordbox_id: str) -> dict:
        """Point a section at one of this Rekordbox's My Tag categories. Nothing is written to
        Rekordbox. If another section used that category, the two swap."""
        with self.lock:
            lib = self.library()
            if cat not in CATEGORIES or rekordbox_id not in {c["id"] for c in lib["rekordboxCategories"]}:
                raise BadRequest("unknown section or Rekordbox category")
            if any(q.get("kind") == "tagdef" or q.get("addTags") or q.get("removeTags") for q in self.pending()):
                raise BadRequest("des changements de tags attendent d'être écrits : ferme Rekordbox d'abord")
            ids = {c: s["rekordboxId"] for c, s in lib["sections"].items()}
            other = next((c for c, i in ids.items() if i == rekordbox_id and c != cat), None)
            if other:
                if cat in ids:
                    ids[other] = ids[cat]
                else:
                    del ids[other]
            ids[cat] = rekordbox_id
            save_sections(**{c: ids.get(c) for c in CATEGORIES})
            self._library_cache = None
            return self.library()["sections"]

    def set_single(self, cat: str, on) -> dict:
        """One tag per track in this section, or several. A TagSync setting: nothing in Rekordbox."""
        with self.lock:
            if cat not in CATEGORIES or not isinstance(on, bool):
                raise BadRequest("unknown section")
            save_sections(single=[c for c in CATEGORIES if (on if c == cat else c in single_sections())])
            return self.library()["sections"]

    # ── Apply (write) ────────────────────────────────────────────────────────

    def apply(self) -> dict:
        with self.lock:
            queue = self.pending()
            if not queue:
                return {"status": "nothing_to_apply"}
            conflicts = self.conflicts()
            if conflicts:
                # The phone and the Mac disagree: nothing is written until it is settled on the Mac.
                return {"status": "conflicts", "conflicts": conflicts, "pending": len(queue)}
            if rekordbox_running():
                return {"status": "rekordbox_running", "pending": len(queue)}

            backup = backup_master_db(self.master_db_path())
            db = self.open_db()
            try:
                results = apply_in_order(db, [q for q in queue if q.get("kind") != "playlist"])
                results += apply_playlists(db, [q for q in queue if q.get("kind") == "playlist"])
                db.commit()
            except Exception as exc:  # leave the queue untouched on failure
                db.rollback()
                return {"status": "error", "error": str(exc), "pending": len(queue)}
            finally:
                db.close()

            write_json(QUEUE_PATH, [])
            self._library_cache = None

        # Outside the lock: Music.app can take a while and the phone may be pulling.
        music = sync_music(results) if self.music_sync else {"status": "disabled"}

        with self.lock:
            entry = {"appliedAt": iso_now(), "backup": backup.name, "results": results, "music": music}
            history = read_json(HISTORY_PATH, [])
            history.append(entry)
            write_json(HISTORY_PATH, history[-50:])
            self.last_apply = entry
        summary = summarise(results, music)
        print(f"[apply] {summary} (backup: {backup.name})")
        return {"status": "applied", "summary": summary, **entry}

    def apply_loop(self) -> None:
        while True:
            time.sleep(APPLY_POLL_SECONDS)
            try:
                if self.pending() and not rekordbox_running():
                    self.apply()
            except Exception as exc:
                print(f"[apply] background apply failed: {exc}")


# Rekordbox phrase kinds, per track "mood" (see Deep Symmetry's ANLZ notes), mapped to DJ words.
_PHRASES = {
    1: {1: "Intro", 2: "Up", 3: "Down", 5: "Chorus", 6: "Outro"},                       # high
    2: {1: "Intro", 2: "Verse", 3: "Verse", 4: "Verse", 5: "Verse", 6: "Verse", 7: "Verse",
        8: "Bridge", 9: "Chorus", 10: "Outro"},                                          # mid
    3: {1: "Intro", 2: "Verse", 3: "Verse", 4: "Verse", 5: "Verse", 6: "Verse", 7: "Verse",
        8: "Bridge", 9: "Chorus", 10: "Outro"},                                          # low
}
_ROLES = {"Intro": ("intro", "Intro"), "Outro": ("outro", "Outro"), "Chorus": ("drop", "Drop"),
          "Up": ("build", "Montée"), "Down": ("break", "Break"), "Bridge": ("break", "Break"),
          "Verse": ("groove", "Groove")}


def read_sections(db: Rekordbox6Database, content) -> dict:
    """Phrases from the track's .EXT analysis file (PSSI) placed on its beat grid (PQTZ)."""
    try:
        ext = db.read_anlz_file(content, "EXT")
        dat = db.read_anlz_file(content, "DAT")
        pssi = ext.get_tag("PSSI").content if ext is not None else None
        times = list(dat.get_tag("PQTZ").get_times()) if dat is not None else []
    except Exception:
        pssi, times = None, []
    length = float(content.Length or 0)
    if pssi is None or not times:
        return {"sections": [], "length": length}

    def at(beat: int) -> float:
        return float(times[min(max(beat, 1), len(times)) - 1]) if beat <= len(times) else length

    names = _PHRASES.get(int(pssi.mood), _PHRASES[2])
    raw = []
    entries = sorted(pssi.entries, key=lambda e: e.beat)
    for i, e in enumerate(entries):
        end_beat = entries[i + 1].beat if i + 1 < len(entries) else int(pssi.end_beat)
        role, label = _ROLES.get(names.get(int(e.kind), "Verse"), ("groove", "Groove"))
        raw.append({"start": at(int(e.beat)), "end": at(end_beat), "role": role, "label": label})
    merged: list[dict] = []
    for r in raw:  # one block per run of the same kind of phrase
        if merged and merged[-1]["role"] == r["role"]:
            merged[-1]["end"] = r["end"]
        else:
            merged.append(r)
    for m in merged:
        m["start"], m["end"] = round(m["start"], 2), round(m["end"], 2)
    return {"sections": merged, "length": length}


def build_library(db: Rekordbox6Database) -> dict:
    my_tags = list(db.get_my_tag())
    categories = {t.ID: t.Name for t in my_tags if t.ParentID == "root"}
    sections = section_ids(my_tags)
    section_of = {i: cat for cat, i in sections.items()}
    value_by_id = {t.ID: t for t in my_tags if t.ParentID != "root"}

    # TagSync category id → ordered list of available tag values
    my_tag_catalog = {
        cat: [t.Name for t in sorted((v for v in value_by_id.values()
                                      if str(v.ParentID) == sections.get(cat)),
                                     key=lambda v: v.Seq or 0)]
        for cat in CATEGORIES
    }

    tags_by_content: dict[str, list[DjmdMyTag]] = {}
    for s in db.get_my_tag_songs():
        if s.rb_local_deleted:
            continue
        v = value_by_id.get(s.MyTagID)
        if v:
            tags_by_content.setdefault(s.ContentID, []).append(v)

    tags: dict[str, dict] = {}
    track_rows: list[dict] = []
    title_artist_by_id: dict[str, dict] = {}
    for c in db.get_content():
        if c.rb_local_deleted or not c.Title:
            continue
        title = c.Title.strip()
        artist = (c.ArtistName or "").strip()
        title_artist_by_id[c.ID] = {"title": title, "artist": artist}
        path = c.FolderPath or ""
        track_rows.append({"id": c.ID, "title": title, "artist": artist,
                           "album": c.AlbumName or "", "bpm": round((c.BPM or 0) / 100, 2),
                           "key": normalise_key(c.KeyName or ""), "duration": int(c.Length or 0),
                           "path": path, "playable": path.startswith("/") and Path(path).exists(),
                           "addedAt": c.created_at.isoformat(timespec="seconds") if c.created_at else None})

        entry = {"energy": [], "style": [], "components": [], "situation": [],
                 "rekordboxTags": [],
                 "rating": int(c.Rating or 0),
                 "bpm": round((c.BPM or 0) / 100, 2),
                 "key": normalise_key(c.KeyName or ""),
                 "genre": c.GenreName or "",
                 "label": c.LabelName or ""}
        for v in tags_by_content.get(c.ID, []):
            cat = section_of.get(str(v.ParentID))
            if cat and v.Name not in entry[cat]:
                entry[cat].append(v.Name)
            if v.Name not in entry["rekordboxTags"]:
                entry["rekordboxTags"].append(v.Name)
        tags[f"{title}|||{artist}"] = entry

    playlists = build_playlists(db, title_artist_by_id)
    return {"version": VERSION, "generatedAt": iso_now(), "trackCount": len(tags),
            "tags": tags, "playlists": playlists, "myTags": my_tag_catalog, "tracks": track_rows,
            "sections": {cat: {"name": categories.get(i, ""), "rekordboxId": i} for cat, i in sections.items()},
            "renamedTags": [{"category": section_of[r["rekordboxId"]], "from": r["from"], "to": r["to"]}
                            for r in read_json(SECTIONS_PATH, {}).get("renamed", [])
                            if r["rekordboxId"] in section_of],
            "rekordboxCategories": [{"id": str(i), "name": n} for i, n in categories.items()]}


def build_playlists(db: Rekordbox6Database, title_artist_by_id: dict[str, dict]) -> list[dict]:
    nodes = {p.ID: p for p in db.get_playlist() if not p.rb_local_deleted}

    def folder_path(node) -> str:
        parts = []
        parent = nodes.get(node.ParentID)
        while parent is not None:
            parts.append(parent.Name)
            parent = nodes.get(parent.ParentID)
        return "/".join(reversed(parts))

    songs_by_playlist: dict[str, list] = {}
    for s in db.get_playlist_songs():
        if not s.rb_local_deleted:
            songs_by_playlist.setdefault(s.PlaylistID, []).append(s)

    result = []
    for p in sorted(nodes.values(), key=lambda n: (folder_path(n), n.Seq or 0)):
        if p.Attribute != 0:  # 1 = folder, 4 = smart playlist (not resolved)
            continue
        songs = sorted(songs_by_playlist.get(p.ID, []), key=lambda s: s.TrackNo or 0)
        songs = [s for s in songs if s.ContentID in title_artist_by_id]
        tracks = [title_artist_by_id[s.ContentID] for s in songs]
        folder = folder_path(p)
        if tracks or folder == TAGSYNC_FOLDER:
            result.append({"id": p.ID, "name": p.Name, "folderPath": folder, "tracks": tracks,
                           "trackIds": [s.ContentID for s in songs]})
    return result


def overlay_tagdef(result: dict, tags: dict, op: dict) -> None:
    """A pending tag / section definition change, as it will look once written."""
    cat, names = op["category"], result["myTags"].setdefault(op["category"], [])
    if op["op"] == "section":
        result["sections"].setdefault(cat, {})["name"] = op["to"]
    elif op["op"] == "add":
        if op["name"].lower() not in (n.lower() for n in names):
            names.append(op["name"])
    else:
        new = [op["to"]] if op["op"] in ("rename", "merge") else []

        def replaced(values: list) -> list:
            return list(dict.fromkeys(x for n in values for x in (new if n == op["name"] else [n])))

        result["myTags"][cat] = replaced(names)
        for key, entry in tags.items():
            if op["name"] not in (entry.get(cat) or []):
                continue
            entry = copy.deepcopy(entry)
            entry[cat] = replaced(entry[cat])
            # rekordboxTags is flat: the name may also exist in another section.
            if not any(op["name"] in entry[c] for c in CATEGORIES):
                entry["rekordboxTags"] = [n for n in entry["rekordboxTags"] if n != op["name"]]
            entry["rekordboxTags"] += [n for n in new if n not in entry["rekordboxTags"]]
            tags[key] = entry


def with_single(lib: dict) -> dict:
    """Adds the settings that aren't in Rekordbox (read live): one tag per track for some
    sections, and the user's own list of labels."""
    single = single_sections()
    return {**lib, "sections": {c: {**s, "single": c in single} for c, s in lib["sections"].items()},
            "labels": label_list(lib)}


def label_list(lib: dict) -> list[str]:
    """The labels the pickers offer (Mac and iPhone). Until the user edits it in the Mac
    settings: the labels already on their tracks."""
    saved = read_json(LABELS_PATH, None)
    if isinstance(saved, list):
        return saved
    return sorted({e["label"] for e in lib.get("tags", {}).values() if e.get("label")}, key=str.casefold)


def save_labels(labels: list) -> list[str]:
    clean: dict[str, str] = {}
    for name in labels:
        name = str(name).strip()
        if name and name.casefold() not in clean:
            clean[name.casefold()] = name
    out = sorted(clean.values(), key=str.casefold)
    write_json(LABELS_PATH, out)
    return out


# ── Trash ─────────────────────────────────────────────────────────────────────
# Tracks set aside before being deleted. A plain list in TRASH_PATH, never written to
# Rekordbox: the Mac shows them, and deletes them for real only when the user empties it.
# The phone doesn't know file paths, so its entries carry only title + artist; the Mac
# finds the track and shows it before anything is deleted.


def trash_list() -> list[dict]:
    items = read_json(TRASH_PATH, [])
    return items if isinstance(items, list) else []


def trash_add(entries: list) -> list[dict]:
    items = trash_list()
    have_paths = {i["path"] for i in items if i.get("path")}
    have_names = {track_key(i["title"], i["artist"]) for i in items if not i.get("path")}
    for e in entries:
        if not isinstance(e, dict):
            raise BadRequest("each trash entry must be an object")
        title, artist = str(e.get("title") or "").strip(), str(e.get("artist") or "").strip()
        path = str(e.get("path") or "")
        if not title:
            raise BadRequest("a trash entry needs a 'title'")
        if path and not path.startswith("/"):
            raise BadRequest("a trash entry's 'path' must be absolute")
        if (path and path in have_paths) or (not path and track_key(title, artist) in have_names):
            continue
        entry = {"id": uuid.uuid4().hex, "title": title, "artist": artist,
                 "source": "mac" if e.get("source") == "mac" else "phone", "addedAt": iso_now()}
        if path:
            entry["path"] = path
            have_paths.add(path)
        else:
            have_names.add(track_key(title, artist))
        items.append(entry)
    write_json(TRASH_PATH, items)
    return items


def trash_remove(ids: list) -> list[dict]:
    gone = {str(i) for i in ids}
    items = [i for i in trash_list() if i.get("id") not in gone]
    write_json(TRASH_PATH, items)
    return items


def overlay_pending(library: dict, queue: list[dict]) -> dict:
    """Return the library as it will be once the queue is applied, so the phone sees
    a consistent state while changes wait for Rekordbox to close."""
    if not queue:
        return library
    result = dict(library)
    # Tracks waiting to be deleted: gone from the library and every playlist already.
    doomed = {q["delete"]["path"] for q in queue if q.get("delete")}
    if doomed:
        gone = {t["id"] for t in library["tracks"] if t.get("path") in doomed}
        result["tracks"] = [t for t in library["tracks"] if t["id"] not in gone]
        result["playlists"] = [{**p, "trackIds": [i for i in p.get("trackIds", []) if i not in gone]}
                               for p in library["playlists"]]
        library = result
    ops = [q for q in queue if q.get("kind") == "playlist"]
    queue = [q for q in queue if q.get("kind") != "playlist"]
    if ops:
        by_id = {t["id"]: {"title": t["title"], "artist": t["artist"]} for t in library["tracks"]}
        playlists = list(library["playlists"])
        for op in ops:
            idx = next((i for i, p in enumerate(playlists) if p["folderPath"] == TAGSYNC_FOLDER
                        and p["name"].lower() == op["name"].lower()), None)
            if op.get("delete"):
                if idx is not None:
                    playlists.pop(idx)
                continue
            ids = [i for i in op["trackIds"] if i in by_id]
            entry = {"id": playlists[idx]["id"] if idx is not None else None, "name": op["name"],
                     "folderPath": TAGSYNC_FOLDER, "tracks": [by_id[i] for i in ids],
                     "trackIds": ids, "pending": True}
            if idx is None:
                playlists.append(entry)
            else:
                playlists[idx] = entry
        result["playlists"] = playlists
    tags = dict(library["tags"])
    index = {k.lower(): k for k in tags}
    result["myTags"] = {c: list(v) for c, v in library["myTags"].items()}
    result["sections"] = copy.deepcopy(library["sections"])
    for change in queue:
        if change.get("kind") == "tagdef":
            overlay_tagdef(result, tags, change)
            continue
        key = index.get(f"{change['title']}|||{change['artist']}".lower())
        if key is None:
            continue
        entry = copy.deepcopy(tags[key])
        for t in change.get("removeTags", []):
            if t["name"] in entry[t["category"]]:
                entry[t["category"]].remove(t["name"])
            if t["name"] in entry["rekordboxTags"]:
                entry["rekordboxTags"].remove(t["name"])
        for t in change.get("addTags", []):
            if t["name"] not in entry[t["category"]]:
                entry[t["category"]].append(t["name"])
            if t["name"] not in entry["rekordboxTags"]:
                entry["rekordboxTags"].append(t["name"])
        for field in ("rating", "genre", "label", "album"):
            if change.get(field) is not None:
                entry[field] = change[field]
        tags[key] = entry
    result["tags"] = tags
    result["pendingChanges"] = len(queue)
    return result


# ── Changes ───────────────────────────────────────────────────────────────────

class BadRequest(ValueError):
    pass


def is_junk_tag(name: str) -> bool:
    """A "tag" that is really a link (picked up from old Comments fields)."""
    n = name.lower()
    return "http://" in n or "https://" in n or "www." in n or "://" in n


def validate_change(c) -> dict:
    if not isinstance(c, dict):
        raise BadRequest("each change must be an object")
    title = str(c.get("title") or "").strip()
    if not title:
        raise BadRequest("change is missing 'title'")
    out = {"title": title, "artist": str(c.get("artist") or "").strip()}
    for field in ("addTags", "removeTags"):
        tags = []
        for t in c.get(field) or []:
            cat = str((t or {}).get("category", "")).lower()
            name = str((t or {}).get("name", "")).strip()
            if cat not in CATEGORIES or not name:
                raise BadRequest(f"invalid tag in {field}: {t!r}")
            if field == "addTags" and is_junk_tag(name):
                print(f"[changes] ignored link-like tag {name!r} on {title!r}")
                continue
            tags.append({"category": cat, "name": name})
        out[field] = tags
    if c.get("rating") is not None:
        rating = c["rating"]
        if not isinstance(rating, int) or not 0 <= rating <= 5:
            raise BadRequest(f"rating must be an integer 0-5, got {rating!r}")
        out["rating"] = rating
    for field in ("genre", "label", "album", "comment"):
        if c.get(field) is not None:
            out[field] = str(c[field]).strip()
    # New title / artist (e.g. « Free DL » taken out of a title). The track is still found by
    # its current title + artist; Music.app is renamed first so the phone keeps matching it.
    if c.get("rename") is not None:
        r = c["rename"] or {}
        new_title, new_artist = str(r.get("title") or "").strip(), str(r.get("artist") or "").strip()
        if not new_title and not new_artist:
            raise BadRequest("rename needs a 'title' or an 'artist'")
        out["rename"] = {"title": new_title, "artist": new_artist}
    # Remove the track from Rekordbox (every entry of this file), then from Music.app, file to the Trash.
    if c.get("delete"):
        path = str((c["delete"] or {}).get("path") or "") if isinstance(c["delete"], dict) else ""
        if not path.startswith("/"):
            raise BadRequest("delete needs the track's absolute 'path'")
        out["delete"] = {"path": path}
    # Who made the change: the Mac app says so, everything else is the phone.
    out["source"] = "mac" if c.get("source") == "mac" else "phone"
    # A file that moved on disk (e.g. Music re-sorted it into its album folder).
    if c.get("relocate") is not None:
        r = c["relocate"] or {}
        src, dst = str(r.get("from") or ""), str(r.get("to") or "")
        if not (src.startswith("/") and dst.startswith("/") and Path(dst).is_file()):
            raise BadRequest("relocate needs absolute 'from' and an existing 'to' file")
        out["relocate"] = {"from": src, "to": dst}
    return out


def validate_playlist_op(o) -> dict:
    if not isinstance(o, dict):
        raise BadRequest("each playlist must be an object")
    name = str(o.get("name") or "").strip()
    if not name:
        raise BadRequest("playlist is missing 'name'")
    if o.get("delete"):
        return {"kind": "playlist", "name": name, "delete": True}
    ids = o.get("trackIds")
    if not isinstance(ids, list) or not all(isinstance(i, (str, int)) for i in ids):
        raise BadRequest(f"playlist {name!r}: 'trackIds' must be a list of track ids")
    return {"kind": "playlist", "name": name, "trackIds": [str(i) for i in ids]}


def apply_playlists(db: Rekordbox6Database, ops: list[dict]) -> list[dict]:
    """Create / replace / delete playlists inside the top-level "TagSync" folder only."""
    if not ops:
        return []
    nodes = [p for p in db.get_playlist() if not p.rb_local_deleted]
    folder = next((p for p in nodes if p.ParentID == "root" and p.Attribute == 1
                   and p.Name == TAGSYNC_FOLDER), None)
    results = []
    for op in ops:
        res = {"id": op.get("id"), "kind": "playlist", "name": op["name"]}
        if folder is None and not op.get("delete"):
            folder = db.create_playlist_folder(TAGSYNC_FOLDER)
        existing = None
        if folder is not None:
            existing = next((p for p in db.get_playlist(ParentID=folder.ID)
                             if not p.rb_local_deleted and p.Attribute == 0
                             and p.Name.lower() == op["name"].lower()), None)
        if op.get("delete"):
            if existing is not None:
                db.delete_playlist(existing)
            res["status"] = "deleted" if existing is not None else "not_found"
            results.append(res)
            continue
        playlist = existing or db.create_playlist(op["name"], parent=folder)
        for song in list(db.get_playlist_songs(PlaylistID=playlist.ID)):
            db.remove_from_playlist(playlist, song)
        added = 0
        for cid in op["trackIds"]:
            if db.get_content(ID=cid) is not None:
                db.add_to_playlist(playlist, cid)
                added += 1
        res.update(status="applied", created=existing is None, tracks=added,
                   missing=len(op["trackIds"]) - added)
        results.append(res)
    return results


def validate_tagdef(o, sections: dict, catalog: dict) -> dict:
    """`catalog` / `sections`: current state, pending changes included."""
    if not isinstance(o, dict) or o.get("op") not in ("add", "rename", "merge", "delete", "section"):
        raise BadRequest("op must be add, rename, merge, delete or section")
    cat, name, to = str(o.get("category") or ""), str(o.get("name") or "").strip(), str(o.get("to") or "").strip()
    if cat not in CATEGORIES:
        raise BadRequest(f"unknown section {cat!r}")
    if cat not in sections:
        raise BadRequest("choisis d'abord une catégorie Rekordbox pour cette section")
    op, existing = o["op"], catalog.get(cat, [])
    out = {"kind": "tagdef", "op": op, "category": cat, "source": "mac"}
    if op == "section":
        if not to:
            raise BadRequest("il faut un nom de section")
        if any(s.get("name", "").lower() == to.lower() for c, s in sections.items() if c != cat):
            raise BadRequest(f"une autre section s'appelle déjà « {to} »")
        return {**out, "to": to}
    if op == "add":
        new = name
    else:
        if name not in existing:
            raise BadRequest(f"pas de tag « {name} » dans cette section")
        new = to
    if op == "merge":
        if to not in existing or to == name:
            raise BadRequest(f"pas d'autre tag « {to} » dans cette section")
    elif op != "delete":
        if not new or is_junk_tag(new):
            raise BadRequest("il faut un nom de tag (pas un lien)")
        if any(n.lower() == new.lower() for n in existing if not (op == "rename" and n == name)):
            raise BadRequest(f"le tag « {new} » existe déjà dans cette section")
    return {**out, "name": name, **({"to": to} if op in ("rename", "merge") else {})}


def apply_tagdef(db: Rekordbox6Database, op: dict) -> dict:
    my_tags = [t for t in db.get_my_tag() if not t.rb_local_deleted]
    res = {"id": op.get("id"), "kind": "tagdef", "op": op["op"], "category": op["category"],
           "name": op.get("name"), "to": op.get("to"), "status": "applied"}
    cat_id = section_ids(my_tags).get(op["category"])
    def find(name: str):
        values = [t for t in my_tags if cat_id and str(t.ParentID) == cat_id]
        return next((t for t in values if t.Name == name),     # « Dark » and « dark » can both exist
                    next((t for t in values if t.Name.lower() == name.lower()), None))

    row = (next((t for t in my_tags if str(t.ID) == cat_id), None) if op["op"] == "section"
           else find(op["name"]))
    target = find(op["to"]) if op["op"] == "merge" else None

    def forget_renames(name: str) -> list[dict]:
        return [r for r in read_json(SECTIONS_PATH, {}).get("renamed", [])
                if not (r["rekordboxId"] == cat_id and r["from"].lower() == name.lower())]

    if op["op"] == "add":
        save_sections(renamed=forget_renames(op["name"]))      # brought back on purpose
        if cat_id is None:
            res["status"] = "not_found"
        elif row is None:
            create_tag_value(db, op["name"], cat_id, my_tags)
        return res
    if row is None or (op["op"] == "merge" and (target is None or target is row)):
        res["status"] = "not_found"
        return res
    if op["op"] == "section":
        # Keep the link by id before the name stops matching the default one.
        save_sections(**{op["category"]: str(row.ID)})
        row.Name = op["to"]
    elif op["op"] in ("rename", "merge"):
        # Remembered so the Mac app can warn if the old name comes back (a phone that hadn't synced).
        kept = [{**r, "to": op["to"]} if (r["rekordboxId"], r["to"]) == (cat_id, row.Name) else r
                for r in forget_renames(op["name"]) if r["from"].lower() != op["to"].lower() or r["rekordboxId"] != cat_id]
        if op["name"].lower() != op["to"].lower():
            kept.append({"rekordboxId": cat_id, "from": row.Name, "to": op["to"]})
        save_sections(renamed=kept[-200:])
        if op["op"] == "rename":
            row.Name = op["to"]
        else:
            # Tracks keep one tag: those that already have the target just lose the duplicate.
            links = db.get_my_tag_songs().all()
            have = {s.ContentID for s in links if s.MyTagID == target.ID and not s.rb_local_deleted}
            songs = [s for s in links if s.MyTagID == row.ID]
            for song in songs:
                if song.rb_local_deleted or song.ContentID in have:
                    db.delete(song)
                else:
                    song.MyTagID = target.ID
                    have.add(song.ContentID)
            db.flush()
            db.delete(row)
            res["tracks"] = len(songs)
    else:
        songs = [s for s in db.get_my_tag_songs() if s.MyTagID == row.ID]
        for song in songs:
            db.delete(song)
        db.flush()
        db.delete(row)
        res["tracks"] = len(songs)
    db.flush()
    return res


def apply_in_order(db: Rekordbox6Database, queue: list[dict]) -> list[dict]:
    """Track edits and tag definition changes, in the order they were made: an edit queued
    before a rename still uses the old name."""
    results, run = [], []
    for q in queue:
        if q.get("kind") == "tagdef":
            if run:
                results += apply_changes(db, run)
                db.flush()
                run = []
            results.append(apply_tagdef(db, q))
        else:
            run.append(q)
    if run:
        results += apply_changes(db, run)
    return results


# Rows that belong to one track (ContentID), removed with it as Rekordbox does when you delete
# a track from the collection. Playlists and histories are renumbered so no gap is left.
_CONTENT_ROWS = ("DjmdSongMyTag", "DjmdCue", "ContentCue", "ContentFile", "DjmdSongSampler",
                 "DjmdSongHotCueBanklist", "DjmdSongRelatedTracks", "DjmdSongTagList",
                 "DjmdActiveCensor", "ContentActiveCensor", "DjmdMixerParam")


def delete_content(db: Rekordbox6Database, content) -> None:
    """Delete one track from the Rekordbox collection, inside the current transaction
    (pyrekordbox's own remove_from_playlist commits on its own, so it isn't used)."""
    from pyrekordbox.db6 import tables
    now = dt.datetime.now()
    for table, list_col in ((tables.DjmdSongPlaylist, "PlaylistID"), (tables.DjmdSongHistory, "HistoryID")):
        for row in db.query(table).filter(table.ContentID == content.ID).all():
            parent, number = getattr(row, list_col), row.TrackNo
            db.delete(row)
            db.flush()
            later = (db.query(table).filter(getattr(table, list_col) == parent, table.TrackNo > number)
                     .order_by(table.TrackNo).all())
            with db.registry.disabled():
                for other in later:
                    other.TrackNo -= 1
                    other.updated_at = now
            if later:
                db.registry.on_move(later)
    for name in _CONTENT_ROWS:
        table = getattr(tables, name, None)
        if table is None or not hasattr(table, "ContentID"):
            continue
        for row in db.query(table).filter(table.ContentID == content.ID).all():
            db.delete(row)
    db.delete(content)
    db.flush()


def apply_changes(db: Rekordbox6Database, queue: list[dict]) -> list[dict]:
    my_tags = list(db.get_my_tag())
    cat_ids = section_ids(my_tags)
    value_ids = {(str(t.ParentID), t.Name.lower()): t.ID for t in my_tags if t.ParentID != "root"}

    contents = {}
    for c in db.get_content():
        if c.Title and not c.rb_local_deleted:
            contents.setdefault(track_key(c.Title, c.ArtistName), c)

    assignments: dict[str, dict[str, DjmdSongMyTag]] = {}
    for s in db.get_my_tag_songs():
        if not s.rb_local_deleted:
            assignments.setdefault(s.ContentID, {})[s.MyTagID] = s

    # Several Rekordbox entries can point at the same file: a relocate moves all of them.
    by_path: dict[str, list] = {}
    for c in db.get_content():
        if c.FolderPath and not c.rb_local_deleted:
            by_path.setdefault(c.FolderPath, []).append(c)

    results = []
    for change in queue:
        res = {"id": change.get("id"), "title": change["title"], "artist": change["artist"],
               "added": [], "removed": [], "createdTags": []}
        if change.get("delete"):
            path = change["delete"]["path"]
            found = by_path.pop(path, [])
            if not found:
                res["status"] = "not_found"
            else:
                for content in found:
                    delete_content(db, content)
                    for key, c in list(contents.items()):
                        if c is content:
                            del contents[key]
                res["deleted"] = {"path": path, "entries": len(found)}
                res["status"] = "applied"
            results.append(res)
            continue
        if change.get("relocate"):
            r = change["relocate"]
            found = by_path.pop(r["from"], [])
            if not found:
                res["status"] = "not_found"
            else:
                for content in found:
                    content.FolderPath = r["to"]
                    content.FileNameL = Path(r["to"]).name
                    # With the file: exactly these entries, even when another has the same title.
                    if change.get("album") == "" and content.AlbumID:
                        content.AlbumID = None
                by_path.setdefault(r["to"], []).extend(found)
                res["relocated"] = {**r, "entries": len(found)}
                res["status"] = "applied"
            results.append(res)
            continue
        content = contents.get(track_key(change["title"], change["artist"]))
        if content is None:
            res["status"] = "not_found"
            results.append(res)
            continue
        current = assignments.setdefault(content.ID, {})

        for tag in change.get("addTags", []):
            cat_id = cat_ids.get(tag["category"])
            if cat_id is None:
                cat_id = create_category(db, CATEGORIES[tag["category"]], my_tags)
                cat_ids[tag["category"]] = cat_id
            vkey = (cat_id, tag["name"].lower())
            if vkey not in value_ids:
                value_ids[vkey] = create_tag_value(db, tag["name"], cat_id, my_tags)
                res["createdTags"].append(tag["name"])
            tag_id = value_ids[vkey]
            if tag_id not in current:
                row = DjmdSongMyTag.create(ID=str(uuid.uuid4()), MyTagID=tag_id, ContentID=content.ID,
                                           TrackNo=None, UUID=str(uuid.uuid4()),
                                           rb_data_status=0, rb_local_data_status=0,
                                           rb_local_deleted=0, rb_local_synced=0,
                                           created_at=now(), updated_at=now())
                db.add(row)
                current[tag_id] = row
                res["added"].append(tag["name"])

        for tag in change.get("removeTags", []):
            cat_id = cat_ids.get(tag["category"])
            tag_id = value_ids.get((cat_id, tag["name"].lower()))
            row = current.pop(tag_id, None) if tag_id else None
            if row is not None:
                if sa_inspect(row).pending:
                    # Added earlier in this same batch (tag added then removed): just drop it.
                    db.session.expunge(row)
                else:
                    db.delete(row)
                res["removed"].append(tag["name"])

        if "rating" in change and int(content.Rating or 0) != change["rating"]:
            res["rating"] = {"from": int(content.Rating or 0), "to": change["rating"]}
            content.Rating = change["rating"]

        if change.get("genre") and change["genre"] != (content.GenreName or ""):
            genre = db.get_genre(Name=change["genre"]).first() or db.add_genre(change["genre"])
            res["genre"] = {"from": content.GenreName or "", "to": change["genre"]}
            content.GenreID = genre.ID

        if change.get("label") and change["label"] != (content.LabelName or ""):
            label = db.get_label(Name=change["label"]).first() or db.add_label(change["label"])
            res["label"] = {"from": content.LabelName or "", "to": change["label"]}
            content.LabelID = label.ID
        elif change.get("label") == "" and content.LabelID:
            # An empty label clears it (a wrong or unknown label from the file's tags).
            res["label"] = {"from": content.LabelName or "", "to": ""}
            content.LabelID = None

        if change.get("album") and change["album"] != (content.AlbumName or ""):
            album = db.get_album(Name=change["album"]).first() or db.add_album(change["album"])
            res["album"] = {"from": content.AlbumName or "", "to": change["album"]}
            content.AlbumID = album.ID
        elif change.get("album") == "" and content.AlbumID:
            # An empty album clears it (e.g. a downloader's name stored as the album).
            res["album"] = {"from": content.AlbumName or "", "to": ""}
            content.AlbumID = None

        if "comment" in change and change["comment"] != (content.Commnt or ""):
            # "" clears it (e.g. a store's "Visit https://…" left in the file's tags).
            res["comment"] = {"from": content.Commnt or "", "to": change["comment"]}
            content.Commnt = change["comment"]

        if change.get("rename"):
            r = change["rename"]
            before = {"title": content.Title or "", "artist": content.ArtistName or ""}
            if r["title"] and r["title"] != (content.Title or ""):
                content.Title = r["title"]
            if r["artist"] and r["artist"] != (content.ArtistName or ""):
                artist = db.get_artist(Name=r["artist"]).first() or db.add_artist(r["artist"])
                content.ArtistID = artist.ID
            after = {"title": r["title"] or before["title"], "artist": r["artist"] or before["artist"]}
            if after != before:
                res["renamed"] = {"from": before, "to": after}
                # Later changes in the same batch may already use the new name.
                contents.setdefault(track_key(after["title"], after["artist"]), content)

        wanted = {k: change[k] for k in ("rating", "genre", "label") if change.get(k)}
        if wanted:
            res["music"] = {**wanted, "path": content.FolderPath or ""}

        res["status"] = "applied"
        results.append(res)
    return results


def create_category(db, name: str, my_tags: list) -> str:
    new_id = str(db.generate_unused_id(DjmdMyTag))
    seq = max((t.Seq or 0 for t in my_tags if t.ParentID == "root"), default=0) + 1
    row = new_my_tag(new_id, name, "root", seq, attribute=1)
    db.add(row)
    db.flush()
    my_tags.append(row)
    return new_id


def create_tag_value(db, name: str, category_id: str, my_tags: list) -> str:
    new_id = str(db.generate_unused_id(DjmdMyTag))
    seq = max((t.Seq or 0 for t in my_tags if t.ParentID == category_id), default=0) + 1
    row = new_my_tag(new_id, name, category_id, seq, attribute=0)
    db.add(row)
    db.flush()
    my_tags.append(row)
    return new_id


def new_my_tag(id_: str, name: str, parent: str, seq: int, attribute: int) -> DjmdMyTag:
    return DjmdMyTag.create(ID=id_, Seq=seq, Name=name, Attribute=attribute, ParentID=parent,
                            UUID=str(uuid.uuid4()), rb_data_status=0, rb_local_data_status=0,
                            rb_local_deleted=0, rb_local_synced=0,
                            created_at=now(), updated_at=now())


def summarise(results: list[dict], music: dict | None = None) -> str:
    lists = [r for r in results if r.get("kind") == "playlist"]
    defs = [r for r in results if r.get("kind") == "tagdef"]
    results = [r for r in results if not r.get("kind")]
    if defs and not results:
        return f"{len(defs)} tag definition(s) changed" + (f"; {len(lists)} playlist(s) written" if lists else "")
    applied = [r for r in results if r.get("status") == "applied"]
    missing = [r for r in results if r.get("status") == "not_found"]
    added = sum(len(r["added"]) for r in applied)
    removed = sum(len(r["removed"]) for r in applied)
    ratings = sum(1 for r in applied if "rating" in r)
    genres = sum(1 for r in applied if "genre" in r)
    labels = sum(1 for r in applied if "label" in r)
    renamed = sum(1 for r in applied if "renamed" in r)
    deleted = sum(1 for r in applied if "deleted" in r)
    if lists and not results:
        return f"{len(lists)} playlist(s) written"
    return (f"{len(applied)} track(s) updated: +{added} tag(s), -{removed} tag(s), "
            f"{ratings} rating(s), {genres} genre(s), {labels} label(s)"
            + (f", {renamed} renamed" if renamed else "")
            + (f", {deleted} deleted" if deleted else "")
            + f"; {len(missing)} not found"
            + (f"; {len(lists)} playlist(s) written" if lists else "")
            + music_summary(music))


# ── Music.app (keeps the iTunes/Music library in step with Rekordbox) ──────────

def music_summary(music: dict | None) -> str:
    if not music or music.get("status") in (None, "disabled", "nothing_to_do"):
        return ""
    if music["status"] == "error":
        return f" | Music.app: error ({music.get('error', '')[:80]})"
    d = music.get("deleted")
    gone = (f" | deleted: {d['removedFromMusic']} from Music.app, {d['trashed']} file(s) to the Trash"
            + (f", errors: {'; '.join(d['errors'])[:120]}" if d["errors"] else "")) if d else ""
    if "updated" not in music:
        return gone
    return (f" | Music.app: {music['updated']} updated, {len(music['notFound'])} not found, "
            f"{len(music['ambiguous'])} ambiguous; labels in files: {music['labelsWritten']}" + gone)


def build_music_script(updates: list[dict], write: bool) -> str:
    """One AppleScript for all tracks. Matches by name + artist; when several Music
    tracks match, uses the one whose file is the Rekordbox file. Returns one line per
    track: OK|NOTFOUND|AMBIGUOUS|ERROR <tab> index <tab> details."""
    from tagsync_to_itunes import escape_as
    lines = ['set _out to ""', 'tell application "Music"']
    for i, u in enumerate(updates):
        t, a, p = escape_as(u["title"]), escape_as(u["artist"]), escape_as(u.get("path", ""))
        lines += [
            "    try",
            f'        set _ms to (every file track of library playlist 1 whose name is "{t}" and artist is "{a}")',
            "        set _t to missing value",
            "        if (count of _ms) is 1 then",
            "            set _t to item 1 of _ms",
            "        else",
            "            repeat with _c in _ms",
            "                try",
            f'                    if POSIX path of ((location of _c) as alias) is "{p}" then set _t to contents of _c',
            "                end try",
            "            end repeat",
            "        end if",
            "        if _t is missing value then",
            f'            if (count of _ms) is 0 then set _out to _out & "NOTFOUND\t{i}\n"',
            f'            if (count of _ms) > 1 then set _out to _out & "AMBIGUOUS\t{i}\n"',
            "        else",
        ]
        if write:
            if u.get("rating"):
                lines.append(f"            set rating of _t to {int(u['rating']) * 20}")
            if u.get("genre"):
                lines.append(f'            set genre of _t to "{escape_as(u["genre"])}"')
        lines += [
            f'            set _out to _out & "OK\t{i}\t" & (rating of _t) & "\t" & (genre of _t) & "\n"',
            "        end if",
            "    on error _e",
            f'        set _out to _out & "ERROR\t{i}\t" & _e & "\n"',
            "    end try",
        ]
    lines += ["end tell", "return _out"]
    return "\n".join(lines)


def run_music_script(updates: list[dict], write: bool) -> list[tuple[str, int, str]]:
    script = build_music_script(updates, write)
    proc = subprocess.run(["osascript", "-"], input=script, capture_output=True, text=True, timeout=600)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "osascript failed")
    rows = []
    for line in proc.stdout.strip().splitlines():
        parts = line.split("\t")
        if len(parts) >= 2 and parts[1].isdigit():
            rows.append((parts[0], int(parts[1]), "\t".join(parts[2:])))
    return rows


def delete_files(deleted: list[dict]) -> dict:
    """Tracks deleted from Rekordbox: out of Music.app too, and their file to the Trash
    (Music moves the files it manages there itself; any other file goes with /usr/bin/trash)."""
    from tagsync_to_itunes import escape_as
    out = {"removedFromMusic": 0, "trashed": 0, "errors": []}
    for d in deleted:
        path = d["path"]
        existed = Path(path).exists()
        t, a, p = escape_as(d["title"]), escape_as(d["artist"]), escape_as(path)
        script = "\n".join([
            'tell application "Music"',
            # Found by its file: Music's name can differ from Rekordbox's (a title fixed in Rekordbox
            # only). Looked for among the same artist's tracks, then the same title's, then all.
            f'    set _ms to (every file track of library playlist 1 whose artist is "{a}")',
            f'    if (count of _ms) is 0 then set _ms to (every file track of library playlist 1 whose name is "{t}")',
            '    set _n to 0',
            '    repeat with _c in _ms',
            '        try',
            f'            if POSIX path of ((location of _c) as alias) is "{p}" then',
            '                delete _c',
            '                set _n to _n + 1',
            '            end if',
            '        end try',
            '    end repeat',
            '    if _n is 0 then',
            '        repeat with _c in (every file track of library playlist 1)',
            '            try',
            f'                if POSIX path of ((location of _c) as alias) is "{p}" then',
            '                    delete _c',
            '                    set _n to _n + 1',
            '                end if',
            '            end try',
            '        end repeat',
            '    end if',
            '    return _n',
            'end tell'])
        try:
            proc = subprocess.run(["osascript", "-"], input=script, capture_output=True, text=True, timeout=120)
            if proc.returncode == 0 and proc.stdout.strip().isdigit():
                out["removedFromMusic"] += int(proc.stdout.strip())
            elif proc.returncode != 0:
                out["errors"].append(f"Music: {proc.stderr.strip()[:120]}")
        except Exception as exc:
            out["errors"].append(f"Music: {exc}")
        if Path(path).exists():
            proc = subprocess.run(["/usr/bin/trash", path], capture_output=True, text=True)
            if proc.returncode != 0:
                out["errors"].append(f"trash: {proc.stderr.strip()[:120]}")
        if existed and not Path(path).exists():
            out["trashed"] += 1
    return out


def sync_music(results: list[dict]) -> dict:
    """After a Rekordbox write: set the same rating/genre in Music.app and write the
    label into the audio file (TPUB / Publisher), so a later "Get Track Info from
    iTunes" in Rekordbox doesn't bring back old values. Deleted tracks leave Music too."""
    deleted = [{"title": r["title"], "artist": r["artist"], "path": r["deleted"]["path"]}
               for r in results if r.get("status") == "applied" and r.get("deleted")]
    files = delete_files(deleted) if deleted else None
    updates = [{"title": r["title"], "artist": r["artist"], **r["music"]}
               for r in results if r.get("status") == "applied" and r.get("music")]
    if not updates:
        return {"status": "done", "deleted": files} if files else {"status": "nothing_to_do"}
    out = {"status": "done", "updated": 0, "notFound": [], "ambiguous": [], "errors": [],
           "labelsWritten": 0, "labelErrors": [], **({"deleted": files} if files else {})}
    music_updates = [u for u in updates if u.get("rating") or u.get("genre")]
    if music_updates:
        try:
            rows = run_music_script(music_updates, write=True)
        except Exception as exc:
            return {**out, "status": "error", "error": str(exc)}
        for kind, i, detail in rows:
            name = f"{music_updates[i]['title']} — {music_updates[i]['artist']}"
            if kind == "OK":
                out["updated"] += 1
            elif kind == "NOTFOUND":
                out["notFound"].append(name)
            elif kind == "AMBIGUOUS":
                out["ambiguous"].append(name)
            else:
                out["errors"].append(f"{name}: {detail}")
    for u in updates:
        if not u.get("label"):
            continue
        try:
            from tagsync_to_itunes import write_label_to_file, MUTAGEN_AVAILABLE
        except ImportError:
            MUTAGEN_AVAILABLE = False
        if not MUTAGEN_AVAILABLE:
            out["labelErrors"].append("mutagen not installed (pip install mutagen)")
            break
        if u.get("path") and write_label_to_file(u["path"], u["label"], dry_run=False):
            out["labelsWritten"] += 1
        else:
            out["labelErrors"].append(f"{u['title']} — {u['artist']}")
    return out


def backup_master_db(master: Path) -> Path:
    """Copy master.db together with its -wal/-shm files (SQLite WAL mode keeps recent
    writes there, so master.db alone can be an incomplete backup)."""
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    dest = BACKUP_DIR / f"master.{now():%Y%m%d-%H%M%S}.db"
    shutil.copy2(master, dest)
    for suffix in ("-wal", "-shm"):
        side = master.with_name(master.name + suffix)
        if side.exists():
            shutil.copy2(side, dest.with_name(dest.name + suffix))
    for old in sorted(BACKUP_DIR.glob("master.*.db"))[:-KEEP_BACKUPS]:
        for f in (old, old.with_name(old.name + "-wal"), old.with_name(old.name + "-shm")):
            f.unlink(missing_ok=True)
    return dest


# ── HTTP ──────────────────────────────────────────────────────────────────────

def make_handler(bridge: Bridge, token: str):
    library_id = bridge.library_id()

    class Handler(BaseHTTPRequestHandler):
        server_version = f"TagSyncBridge/{VERSION}"

        def log_message(self, fmt, *args):
            print(f"[http] {self.address_string()} {fmt % args}")

        def send_json(self, status: int, body) -> None:
            data = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def authorised(self) -> bool:
            if secrets.compare_digest(self.headers.get("X-TagSync-Token", ""), token):
                bridge.last_activity = time.monotonic()
                return True
            self.send_json(401, {"error": "missing or invalid X-TagSync-Token"})
            return False

        def status(self) -> dict:
            return {"version": VERSION, "host": socket.gethostname(),
                    "libraryId": library_id, "isCopy": bool(bridge.db_dir),
                    "rekordboxRunning": rekordbox_running(),
                    "pendingChanges": len(bridge.pending()),
                    "conflicts": len(bridge.conflicts()),
                    "lastApply": bridge.last_apply and {
                        "appliedAt": bridge.last_apply["appliedAt"],
                        "summary": summarise(bridge.last_apply["results"])}}

        def do_GET(self):
            path = self.path.split("?")[0].rstrip("/")
            try:
                if path == "/status":
                    return self.send_json(200, self.status())
                if not self.authorised():
                    return
                if path == "/library":
                    return self.send_json(200, bridge.library())
                if path == "/changes":
                    return self.send_json(200, {"pending": bridge.pending()})
                if path == "/tracks":
                    return self.send_json(200, bridge.tracks())
                if path == "/conflicts":
                    return self.send_json(200, {"conflicts": bridge.conflicts()})
                if path == "/sections":
                    from urllib.parse import parse_qs, urlsplit
                    track_id = (parse_qs(urlsplit(self.path).query).get("id") or [""])[0]
                    if not track_id:
                        raise BadRequest("missing ?id=")
                    return self.send_json(200, bridge.sections(track_id))
                if path == "/history":
                    return self.send_json(200, {"history": read_json(HISTORY_PATH, [])})
                if path == "/trash":
                    return self.send_json(200, {"trash": trash_list()})
                self.send_json(404, {"error": f"unknown endpoint {path}"})
            except Exception as exc:
                self.send_json(500, {"error": str(exc)})

        def do_POST(self):
            path = self.path.split("?")[0].rstrip("/")
            if not self.authorised():
                return
            try:
                if path == "/changes":
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    changes = body.get("changes") if isinstance(body, dict) else None
                    if not isinstance(changes, list):
                        raise BadRequest("body must be {\"changes\": [...]}")
                    queue = bridge.enqueue(changes)
                    return self.send_json(202, {"queued": len(changes), "pending": len(queue),
                                                "rekordboxRunning": rekordbox_running()})
                if path == "/playlists":
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    ops = body.get("playlists") if isinstance(body, dict) else None
                    if not isinstance(ops, list):
                        raise BadRequest("body must be {\"playlists\": [...]}")
                    queue = bridge.enqueue_playlists(ops)
                    return self.send_json(202, {"queued": len(ops), "pending": len(queue),
                                                "rekordboxRunning": rekordbox_running()})
                if path == "/tagdefs":
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    if isinstance(body, dict) and body.get("op") == "assign":
                        return self.send_json(200, {"sections": bridge.assign_section(
                            str(body.get("category")), str(body.get("to")))})
                    if isinstance(body, dict) and body.get("op") == "single":
                        return self.send_json(200, {"sections": bridge.set_single(
                            str(body.get("category")), body.get("on"))})
                    return self.send_json(202, {"pending": len(bridge.enqueue_tagdef(body))})
                if path == "/labels":
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    labels = body.get("labels") if isinstance(body, dict) else None
                    if not isinstance(labels, list):
                        raise BadRequest("body must be {\"labels\": [...]}")
                    with bridge.lock:
                        return self.send_json(200, {"labels": save_labels(labels)})
                if path == "/trash":
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    if not isinstance(body, dict) or not (isinstance(body.get("add"), list)
                                                          or isinstance(body.get("remove"), list)):
                        raise BadRequest("body must be {\"add\": [...]} or {\"remove\": [...]}")
                    with bridge.lock:
                        items = trash_add(body["add"]) if isinstance(body.get("add"), list) else trash_list()
                        if isinstance(body.get("remove"), list):
                            items = trash_remove(body["remove"])
                    return self.send_json(200, {"trash": items})
                if path == "/conflicts/resolve":
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    if not isinstance(body, dict) or not body.get("key") or not body.get("field"):
                        raise BadRequest("body must be {\"key\", \"field\", \"keep\"}")
                    left = bridge.resolve_conflict(str(body["key"]), str(body["field"]), str(body.get("keep")))
                    return self.send_json(200, {"conflicts": left})
                if path == "/artwork":
                    import base64
                    length = int(self.headers.get("Content-Length") or 0)
                    body = json.loads(self.rfile.read(length) or b"{}")
                    if not isinstance(body, dict) or not body.get("id") or not body.get("image"):
                        raise BadRequest("body must be {\"id\": ..., \"image\": base64}")
                    image = base64.b64decode(body["image"], validate=True)
                    return self.send_json(200, bridge.write_artwork(str(body["id"]), image,
                                                                    album=str(body.get("album") or "").strip()))
                if path == "/apply":
                    result = bridge.apply()
                    code = {"rekordbox_running": 409, "conflicts": 409, "error": 500}.get(result["status"], 200)
                    return self.send_json(code, result)
                self.send_json(404, {"error": f"unknown endpoint {path}"})
            except (BadRequest, json.JSONDecodeError) as exc:
                self.send_json(400, {"error": str(exc)})
            except Exception as exc:
                self.send_json(500, {"error": str(exc)})

    return Handler


def load_token() -> str:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    if TOKEN_PATH.exists():
        return TOKEN_PATH.read_text().strip()
    token = secrets.token_urlsafe(16)
    TOKEN_PATH.write_text(token + "\n")
    TOKEN_PATH.chmod(0o600)
    return token


def launchd_sockets(name: str = "Listener") -> list[socket.socket]:
    """Sockets that launchd opened for us (on-demand start, see TagSync.app or install_bridge.sh)."""
    import ctypes
    libc = ctypes.CDLL(None)
    fds = ctypes.POINTER(ctypes.c_int)()
    count = ctypes.c_size_t()
    err = libc.launch_activate_socket(name.encode(), ctypes.byref(fds), ctypes.byref(count))
    if err != 0:
        raise SystemExit(f"[Error] launch_activate_socket failed ({err}) — run this via TagSync.app or install_bridge.sh, "
                         "or without --launchd")
    socks = [socket.socket(fileno=fds[i]) for i in range(count.value)]
    libc.free(fds)
    return socks


def lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.0.2.1", 9))  # no packet is sent; just picks the outgoing interface
            return s.getsockname()[0]
    except OSError:
        return socket.gethostname()


def advertise_bonjour(port: int) -> subprocess.Popen | None:
    """Advertise _tagsync._tcp so the iPhone app can find the Mac automatically."""
    try:
        return subprocess.Popen(["dns-sd", "-R", "TagSync Bridge", "_tagsync._tcp", "local", str(port)],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except FileNotFoundError:
        print("[bonjour] dns-sd not found — the app will need the Mac's IP address")
        return None


def main() -> None:
    parser = argparse.ArgumentParser(description="Wi-Fi bridge between TagSync (iPhone) and Rekordbox")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--db-dir", default=None,
                        help="Rekordbox data folder (default: auto-detect). Point at a copy to test safely.")
    parser.add_argument("--data-dir", default=None,
                        help="Where the queue, history, token and backups live (default: data/)")
    parser.add_argument("--no-music", action="store_true",
                        help="Don't update Music.app / audio files after writing to Rekordbox")
    parser.add_argument("--idle-exit", type=int, default=0, metavar="MINUTES",
                        help="Quit after MINUTES without phone activity and nothing waiting "
                             "to be written (0 = never)")
    parser.add_argument("--no-bonjour", action="store_true")
    parser.add_argument("--launchd", action="store_true",
                        help="Started on demand by launchd (TagSync.app or install_bridge.sh): use the socket it "
                             "hands over; launchd also does the Bonjour advert")
    args = parser.parse_args()
    if args.data_dir:
        set_data_dir(Path(args.data_dir).resolve())

    # Music.app and the audio files are always the REAL ones, so never touch them while
    # testing against a copy of the Rekordbox database.
    music_sync = not args.no_music and not args.db_dir
    bridge = Bridge(args.db_dir, music_sync=music_sync)
    token = load_token()
    print(f"Rekordbox database : {bridge.master_db_path()}")
    if not args.launchd:  # under launchd the phone is already waiting: build it on first /library
        lib = bridge.library()
        print(f"Library            : {lib['trackCount']} tracks, {len(lib['playlists'])} playlists")
    print(f"Pending changes    : {len(bridge.pending())}")
    print(f"Music.app sync     : {'on (rating, genre, label in files)' if music_sync else 'off'}"
          + ("  — off because --db-dir points at a copy" if args.db_dir and not args.no_music else ""))

    threading.Thread(target=bridge.apply_loop, daemon=True).start()
    bonjour = None if (args.no_bonjour or args.launchd) else advertise_bonjour(args.port)

    if args.launchd:
        sock = launchd_sockets()[0]
        server = ThreadingHTTPServer(sock.getsockname()[:2], make_handler(bridge, token),
                                     bind_and_activate=False)
        server.socket.close()
        server.socket = sock
        args.port = sock.getsockname()[1]
    else:
        server = ThreadingHTTPServer((args.host, args.port), make_handler(bridge, token))

    # Closing the Terminal window (SIGHUP) or `kill` (SIGTERM) must also stop the
    # Bonjour advert, otherwise the phone keeps finding a bridge that isn't there.
    def stop(signum, frame):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGHUP, stop)

    if args.idle_exit > 0:
        def idle_watch():
            while True:
                time.sleep(30)
                idle = time.monotonic() - bridge.last_activity
                if idle > args.idle_exit * 60 and not bridge.pending():
                    print(f"\nNo activity for {args.idle_exit} min and nothing pending — quitting.")
                    server.shutdown()
                    return
        threading.Thread(target=idle_watch, daemon=True).start()

    print(f"\nTagSync bridge listening on http://{socket.gethostname()}:{args.port}"
          f"  (address for the app: {lan_ip()}:{args.port})")
    print(f"Token (enter once in the app): {token}")
    print("Changes from the phone are written to Rekordbox automatically whenever it is closed.")
    if args.idle_exit > 0:
        print(f"Quits by itself after {args.idle_exit} min without activity (pending writes are finished first).")
    print()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping.")
    finally:
        server.server_close()
        if bonjour:
            bonjour.terminate()
        # Stopped (TagSync updated, `launchctl bootout`, idle exit) while writing to Rekordbox:
        # let that write finish, it's under the lock. launchd waits (ExitTimeOut in the plist).
        with bridge.lock:
            pass


if __name__ == "__main__":
    main()
