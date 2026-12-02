#!/usr/bin/env python3
"""Small artist photos for the Mac app's « Artistes » list, from Deezer's public API.

An artist only gets a photo when Deezer has one of *your* tracks by exactly that artist
name (artist + title search), so homonyms don't get someone else's face. No match → no
photo (the app shows a plain person icon).

Photos are 120 px JPEGs in ~/Library/Application Support/TagSync/artists/<sha1>.jpg,
<sha1> = sha1 of the lowercased artist field. index.json remembers who was already looked
up, so a rerun only checks new artists (--retry to look up the misses again).

  python3 fetch_artist_photos.py            # all artists
  python3 fetch_artist_photos.py --limit 20 # a quick test
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import ssl
import subprocess
import time
import unicodedata
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = Path.home() / "Library/Application Support/TagSync/artists"
INDEX = OUT / "index.json"
BRIDGE = "http://localhost:8765"
SIZE = 120
EMPTY = "d41d8cd98f00b204e9800998ecf8427e"  # md5(""): Deezer's grey avatar
UA = {"User-Agent": "TagSync/1.0"}
try:  # python.org builds don't use the macOS keychain
    import certifi
    CTX = ssl.create_default_context(cafile=certifi.where())
except ImportError:
    CTX = ssl.create_default_context()


def norm(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "", s)


def file_key(artist: str) -> str:
    return hashlib.sha1(artist.strip().lower().encode()).hexdigest()


def get_json(url: str, headers: dict | None = None):
    req = urllib.request.Request(url, headers={**UA, **(headers or {})})
    with urllib.request.urlopen(req, timeout=20, context=CTX) as r:
        return json.load(r)


_last = [0.0]


def deezer(q: str) -> list[dict]:
    # Deezer allows 50 requests / 5 s; stay well under it.
    wait = 0.15 - (time.time() - _last[0])
    if wait > 0:
        time.sleep(wait)
    _last[0] = time.time()
    data = get_json("https://api.deezer.com/search?limit=10&q=" + urllib.parse.quote(q))
    if isinstance(data, dict) and data.get("error"):
        time.sleep(5)
        return deezer(q)
    return data.get("data") or []


def bare_title(title: str, artist: str) -> str:
    t = re.sub(r"[\(\[].*?[\)\]]", "", title)          # (Extended Mix), [LABEL]
    if " - " in t:                                       # « Artist - Title »
        head, tail = t.split(" - ", 1)
        if norm(head) == norm(artist) or len(tail) > 2:
            t = tail
    return t.strip()


def find_photo(artist: str, titles: list[str]) -> str | None:
    want = norm(artist)
    if not want:
        return None
    for title in titles[:3]:
        bt = bare_title(title, artist)
        if not bt:
            continue
        for q in (f'artist:"{artist}" track:"{bt}"', f"{artist} {bt}"):
            for hit in deezer(q):
                a = hit.get("artist") or {}
                if norm(a.get("name", "")) != want:
                    continue
                if norm(bt)[:12] not in norm(hit.get("title", "")):
                    continue
                pic = a.get("picture_medium") or ""
                if pic and "/artist//" not in pic and EMPTY not in pic:  # Deezer placeholder
                    return pic
    return None


def is_placeholder(path: Path) -> bool:
    """Deezer's grey « no photo » avatar: an almost flat light-grey image."""
    try:
        from PIL import Image, ImageStat
    except ImportError:
        return False
    stat = ImageStat.Stat(Image.open(path).convert("L").resize((32, 32)))
    return stat.stddev[0] < 10 and stat.mean[0] > 180


def save(url: str, dest: Path) -> bool:
    tmp = dest.with_suffix(".src")
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=20, context=CTX) as r:
        tmp.write_bytes(r.read())
    subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "70",
                    "-Z", str(SIZE), str(tmp), "--out", str(dest)],
                   check=True, capture_output=True)
    tmp.unlink(missing_ok=True)
    if is_placeholder(dest):
        dest.unlink()
        return False
    return True


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int)
    ap.add_argument("--retry", action="store_true", help="look up artists not found last time")
    args = ap.parse_args()

    token = (Path.home() / "Library/Application Support/TagSync/data/bridge_token.txt").read_text().strip()
    data = get_json(BRIDGE + "/tracks", {"X-TagSync-Token": token})
    tracks = data if isinstance(data, list) else next(v for v in data.values() if isinstance(v, list))
    by_artist: dict[str, list[str]] = {}
    for t in tracks:
        a = (t.get("artist") or "").strip()
        if a:
            by_artist.setdefault(a, []).append(t["title"])

    OUT.mkdir(parents=True, exist_ok=True)
    index = json.loads(INDEX.read_text()) if INDEX.exists() else {}
    todo = [a for a in sorted(by_artist, key=str.lower)
            if a not in index or (args.retry and not index[a])]
    if args.limit:
        todo = todo[:args.limit]
    print(f"{len(by_artist)} artists, {len(todo)} to look up")

    found = 0
    for i, artist in enumerate(todo, 1):
        try:
            url = find_photo(artist, by_artist[artist])
            ok = bool(url) and save(url, OUT / f"{file_key(artist)}.jpg")
            found += ok
            index[artist] = ok
        except Exception as exc:  # network hiccup: leave it for the next run
            print(f"  ! {artist}: {exc}")
        if i % 50 == 0 or i == len(todo):
            INDEX.write_text(json.dumps(index, ensure_ascii=False, indent=0))
            print(f"  {i}/{len(todo)} · {found} photos")
    size = sum(p.stat().st_size for p in OUT.glob("*.jpg"))
    print(f"done: {found} new photos · {sum(index.values())} in all · {size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
