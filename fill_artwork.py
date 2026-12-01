#!/usr/bin/env python3
"""Add a cover to every MP3 of the Rekordbox library that has none.

Same rules as the Mac app:
  1. another copy of the track in the library that has a cover (same artist, same title
     once "(Original Mix)" & co are removed) → that cover, plus its album if the track has none;
  2. otherwise Deezer, then iTunes, then Bandcamp — written only when the title matches
     exactly (same words) and the artist matches, so a remix never gets the original's cover;
     if the library already holds that album (same artist) with a cover, that one is used.

Only the cover (and, when empty, the album) is added: other tags and the audio are untouched.
Every write is logged in the bridge's data/artwork_log.json (undo: --undo).

  python3 fill_artwork.py --dry-run      # report only
  python3 fill_artwork.py                # write
  python3 fill_artwork.py --undo         # remove the covers this tool / the app added
  python3 fill_artwork.py --rekordbox    # show the covers added to MP3s in Rekordbox too

Rekordbox keeps its own copy of each cover (share/PIONEER/Artwork/…/artwork.jpg, _m 240 px,
_s 80 px) at the path stored in the track's ImagePath. For the tracks we gave a cover, that
folder exists but is empty: --rekordbox fills it from the MP3. No database change.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import ssl
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from pathlib import Path

from mutagen.mp3 import MP3

DATA_DIR = Path.home() / "Library/Application Support/TagSync/data"
LOG_PATH = DATA_DIR / "artwork_log.json"

try:
    import certifi
    SSL = ssl.create_default_context(cafile=certifi.where())
except ImportError:  # pragma: no cover
    SSL = ssl.create_default_context()

JUNK = ["original mix", "extended mix", "free dl", "free download", "radio edit", "original"]
STOP = {"the", "feat", "ft", "and", "mix", "remix"}


def clean(title: str) -> str:
    t = title
    for j in JUNK:
        t = re.sub(rf"[\(\[]\s*{re.escape(j)}\s*[\)\]]", "", t, flags=re.I)
    t = re.sub(r"\[[^\]]*\]", "", t)
    return t.strip()


def words(s: str) -> frozenset[str]:
    s = unicodedata.normalize("NFKD", s.casefold())
    s = "".join(ch for ch in s if not unicodedata.combining(ch))
    return frozenset(w for w in re.split(r"[^\w]+", s) if w and w not in STOP)


def artist_ok(a: str, b: str) -> bool:
    x, y = words(a), words(b)
    return bool(x and y) and len(x & y) / min(len(x), len(y)) >= 0.6


def title_exact(a: str, b: str) -> bool:
    x, y = words(clean(a)), words(clean(b))
    return bool(x) and x == y


def main_artist(a: str) -> str:
    return re.split(r"[,&]", a)[0].strip()


def get(url: str, data: bytes | None = None, headers: dict | None = None) -> bytes | None:
    req = urllib.request.Request(url, data=data, headers={"User-Agent": "Mozilla/5.0", **(headers or {})})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, context=SSL, timeout=20) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code in (403, 429, 503):
                time.sleep(5 * (attempt + 1))
                continue
            return None
        except Exception:
            time.sleep(2)
    return None


def image(url: str) -> bytes | None:
    data = get(url)
    return data if data and len(data) > 1000 and data[:3] == b"\xff\xd8\xff" or (data and data[:4] == b"\x89PNG") else None


def deezer(artist: str, title: str):
    q = urllib.parse.urlencode({"q": f"{main_artist(artist)} {clean(title)}", "limit": 10})
    raw = get(f"https://api.deezer.com/search?{q}")
    time.sleep(0.25)
    for it in (json.loads(raw).get("data", []) if raw else []):
        if artist_ok(artist, it["artist"]["name"]) and title_exact(title, it["title"]):
            url = it["album"].get("cover_xl") or it["album"].get("cover_big")
            img = url and image(url)
            if img:
                return img, "Deezer", f'{it["artist"]["name"]} – {it["title"]}', it["album"].get("title")
    return None


def itunes(artist: str, title: str):
    q = urllib.parse.urlencode({"term": f"{main_artist(artist)} {clean(title)}", "entity": "song", "limit": 10})
    raw = get(f"https://itunes.apple.com/search?{q}")
    time.sleep(3.2)  # iTunes allows ~20 searches a minute
    for it in (json.loads(raw).get("results", []) if raw else []):
        if artist_ok(artist, it.get("artistName", "")) and title_exact(title, it.get("trackName", "")):
            url = (it.get("artworkUrl100") or "").replace("100x100", "600x600")
            img = url and image(url)
            if img:
                return img, "iTunes", f'{it.get("artistName")} – {it.get("trackName")}', it.get("collectionName")
    return None


def bandcamp(artist: str, title: str):
    body = json.dumps({"search_text": f"{main_artist(artist)} {clean(title)}", "search_filter": "t",
                       "full_page": False}).encode()
    raw = get("https://bandcamp.com/api/bcsearch_public_api/1/autocomplete_elastic", body,
              {"Content-Type": "application/json"})
    time.sleep(0.5)
    for it in (json.loads(raw).get("auto", {}).get("results", []) if raw else []):
        if not it.get("art_id"):
            continue
        name = it.get("name", "")
        a, t = (name.split(" - ", 1) if " - " in name else (it.get("band_name") or "", name))
        if artist_ok(artist, a) and title_exact(title, t):
            img = image(f'https://f4.bcbits.com/img/a{it["art_id"]}_16.jpg')
            if img:
                return img, "Bandcamp", f"{a} – {t}", it.get("album_name")
    return None


def cover_of(path: str) -> bytes | None:
    try:
        tags = MP3(path).tags
        pics = tags.getall("APIC") if tags else []
        return pics[0].data if pics else None
    except Exception:
        return None


def add_cover(path: str, img: bytes, album: str = "") -> bool:
    """Same write as the bridge's /artwork: APIC (+ TALB if empty), checked afterwards."""
    from mutagen.id3 import APIC, TALB
    audio = MP3(path)
    length = audio.info.length
    if audio.tags is None:
        audio.add_tags()
    if audio.tags.getall("APIC"):
        return False
    v = audio.tags.version[1] if audio.tags.version[1] in (3, 4) else 3
    enc = 3 if v == 4 else 1
    mime = "image/png" if img[:4] == b"\x89PNG" else "image/jpeg"
    audio.tags.add(APIC(encoding=enc, mime=mime, type=3, desc="Cover", data=img))
    if album and not audio.tags.getall("TALB"):
        audio.tags.add(TALB(encoding=enc, text=[album]))
    audio.save(v2_version=v)
    check = MP3(path)
    return bool(check.tags.getall("APIC")) and abs(check.info.length - length) < 0.5


RB_SHARE = Path.home() / "Library/Pioneer/rekordbox/share"
RB_LOG = DATA_DIR / "rekordbox_artwork_log.json"


def rekordbox_artwork(image_path: str, img: bytes) -> str:
    """Writes Rekordbox's three artwork files for one track. Returns what happened."""
    import io
    from PIL import Image
    if not image_path:
        return "no ImagePath"
    target = RB_SHARE / image_path.lstrip("/")
    if target.name != "artwork.jpg" or "PIONEER/Artwork" not in str(target):
        return f"unexpected ImagePath {image_path}"
    if target.exists():
        return "already there"
    target.parent.mkdir(parents=True, exist_ok=True)
    src = Image.open(io.BytesIO(img)).convert("RGB")
    for suffix, size in (("", 800), ("_m", 240), ("_s", 80)):
        im = src.copy()
        if suffix or max(im.size) > size:
            im = im.resize((size, size) if suffix else (size, round(size * im.height / im.width)),
                           Image.LANCZOS)
        im.save(target.with_name(f"artwork{suffix}.jpg"), "JPEG", quality=90)
    return "written"


def rekordbox_fill() -> None:
    log = json.loads(LOG_PATH.read_text()) if LOG_PATH.exists() else []
    ids = {e["id"] for e in log if e.get("verified") and not e.get("undone")}
    from pyrekordbox import Rekordbox6Database
    db = Rekordbox6Database()
    try:
        rows = [(str(c.ID), c.ImagePath or "", c.FolderPath or "", c.Title) for c in db.get_content()
                if str(c.ID) in ids]
    finally:
        db.close()
    done = json.loads(RB_LOG.read_text()) if RB_LOG.exists() else []
    counts: dict[str, int] = {}
    for tid, image_path, path, title in rows:
        img = cover_of(path)
        status = rekordbox_artwork(image_path, img) if img else "no cover in file"
        counts[status] = counts.get(status, 0) + 1
        if status == "written":
            done.append({"id": tid, "imagePath": image_path, "at": time.strftime("%Y-%m-%dT%H:%M:%S")})
        else:
            print(f"  {title}: {status}")
    RB_LOG.write_text(json.dumps(done, indent=1, ensure_ascii=False))
    print(counts)


def library():
    from pyrekordbox import Rekordbox6Database
    db = Rekordbox6Database()
    try:
        return [{"id": str(c.ID), "title": c.Title or "", "artist": c.ArtistName or "",
                 "album": c.AlbumName or "", "path": c.FolderPath or ""} for c in db.get_content()]
    finally:
        db.close()


def undo():
    log = json.loads(LOG_PATH.read_text()) if LOG_PATH.exists() else []
    n = 0
    for e in log:
        if e.get("undone"):
            continue
        try:
            a = MP3(e["path"])
            if a.tags and a.tags.getall("APIC"):
                a.tags.delall("APIC")
                a.save(v2_version=a.tags.version[1] if a.tags.version[1] in (3, 4) else 3)
            e["undone"] = True
            n += 1
        except Exception as exc:
            print("undo failed:", e["path"], exc)
    LOG_PATH.write_text(json.dumps(log, indent=1, ensure_ascii=False))
    print(f"{n} cover(s) removed")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--undo", action="store_true")
    ap.add_argument("--rekordbox", action="store_true")
    ap.add_argument("--only", help="with --rekordbox: a single track id (test)")
    ap.add_argument("--report", default="artwork_report.json")
    args = ap.parse_args()
    if args.undo:
        return undo()
    if args.rekordbox:
        return rekordbox_fill()

    tracks = library()
    mp3 = [t for t in tracks if t["path"].lower().endswith(".mp3") and os.path.exists(t["path"])]
    has_cover = {t["id"]: cover_of(t["path"]) is not None for t in mp3}
    todo = [t for t in mp3 if not has_cover[t["id"]]]
    print(f"{len(todo)} MP3 sans pochette sur {len(mp3)}", flush=True)

    report, log = [], (json.loads(LOG_PATH.read_text()) if LOG_PATH.exists() else [])
    for i, t in enumerate(todo, 1):
        hit, album = None, ""
        # 1. another copy in the library
        for o in mp3:
            if o["id"] != t["id"] and has_cover[o["id"]] and title_exact(t["title"], o["title"]) \
                    and artist_ok(t["artist"], o["artist"]):
                hit = (cover_of(o["path"]), "bibliothèque", f'{o["artist"]} – {o["title"]}', o["album"])
                album = o["album"]
                break
        # 2. online
        if hit is None:
            hit = deezer(t["artist"], t["title"]) or itunes(t["artist"], t["title"]) \
                or bandcamp(t["artist"], t["title"])
            if hit and hit[3]:  # same album already in the library with a cover → use ours
                for o in mp3:
                    if o["album"] and words(o["album"]) == words(hit[3]) and has_cover[o["id"]] \
                            and artist_ok(t["artist"], o["artist"]):
                        hit = (cover_of(o["path"]), "bibliothèque (album)", hit[2], o["album"])
                        album = o["album"]
                        break
        entry = {"id": t["id"], "track": f'{t["artist"]} – {t["title"]}', "path": t["path"],
                 "source": hit[1] if hit else None, "match": hit[2] if hit else None,
                 "album": album if not t["album"] else ""}
        if hit and not args.dry_run:
            ok = add_cover(t["path"], hit[0], entry["album"])
            entry["written"] = ok
            log.append({"id": t["id"], "path": t["path"], "at": time.strftime("%Y-%m-%dT%H:%M:%S"),
                        "source": hit[1], "bytes": len(hit[0]), "album": entry["album"], "verified": ok,
                        "tool": "fill_artwork.py"})
            LOG_PATH.write_text(json.dumps(log, indent=1, ensure_ascii=False))
        report.append(entry)
        print(f"[{i}/{len(todo)}] {'✓ ' + hit[1] if hit else '–'}  {entry['track']}"
              + (f"  ← {hit[2]}" if hit else ""), flush=True)

    Path(args.report).write_text(json.dumps(report, indent=1, ensure_ascii=False))
    found = [r for r in report if r["source"]]
    by = {}
    for r in found:
        by[r["source"]] = by.get(r["source"], 0) + 1
    print(f"\n{len(found)}/{len(report)} trouvées {by}" + ("" if args.dry_run else " — écrites"))


if __name__ == "__main__":
    sys.exit(main())
