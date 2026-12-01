#!/usr/bin/env python3
"""Fill in the label of tracks that have none, but only with a label from your own list
(the "known labels" of the iPhone app). The label is looked up on Bandcamp (the label's
account that hosts the release), then Deezer (release info), for the exact same track (same title words, same artist).

Labels go through the bridge queue like any other edit (source "mac"), so they are written
to Rekordbox when it is closed — with a backup first, and conflicts with the phone respected.

  python3 fill_labels.py --dry-run     # report only
  python3 fill_labels.py               # queue the labels
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

from fill_artwork import SSL, artist_ok, get, main_artist, clean, title_exact, words

ROOT = Path(__file__).resolve().parent
TOKEN = Path.home() / "Library/Application Support/TagSync/data/bridge_token.txt"


def known_labels() -> list[str]:
    """Read the list straight from the iPhone app's source, so there is one list only."""
    src = (ROOT / "TagSyncMac/KnownLabels.swift").read_text()
    block = re.search(r"static let all: \[String\] = \[(.*?)\]", src, re.S).group(1)
    return re.findall(r'"([^"]+)"', block)


def matcher(labels: list[str]):
    """Found label → one of ours. "Afterlife Recordings" → "Afterlife", "MOLEKÜL" → "Molekül"."""
    noise = {"records", "recordings", "rec", "music", "label", "ltd", "limited", "inc"}
    ours = [(l, words(l) - noise or words(l)) for l in labels]

    def match(found: str) -> str | None:
        f = words(found) - noise or words(found)
        for name, w in ours:
            if w and w == f:
                return name
        return None
    return match


_albums: dict[int, str] = {}


def deezer_label(artist: str, title: str) -> tuple[str, str] | None:
    q = urllib.parse.urlencode({"q": f"{main_artist(artist)} {clean(title)}", "limit": 10})
    raw = get(f"https://api.deezer.com/search?{q}")
    time.sleep(0.2)
    for it in (json.loads(raw).get("data", []) if raw else []):
        if artist_ok(artist, it["artist"]["name"]) and title_exact(title, it["title"]):
            aid = it["album"]["id"]
            if aid not in _albums:
                a = get(f"https://api.deezer.com/album/{aid}")
                time.sleep(0.2)
                _albums[aid] = (json.loads(a).get("label") or "") if a else ""
            if _albums[aid]:
                return _albums[aid], f'Deezer · {it["artist"]["name"]} – {it["title"]}'
    return None


def bandcamp_label(artist: str, title: str) -> tuple[str, str] | None:
    body = json.dumps({"search_text": f"{main_artist(artist)} {clean(title)}", "search_filter": "t",
                       "full_page": False}).encode()
    raw = get("https://bandcamp.com/api/bcsearch_public_api/1/autocomplete_elastic", body,
              {"Content-Type": "application/json"})
    time.sleep(0.4)
    for it in (json.loads(raw).get("auto", {}).get("results", []) if raw else []):
        name = it.get("name", "")
        a, t = (name.split(" - ", 1) if " - " in name else (it.get("band_name") or "", name))
        # On a label's Bandcamp the account name is the label (the artist is in the track name).
        if " - " in name and artist_ok(artist, a) and title_exact(title, t) and it.get("band_name"):
            return it["band_name"], f"Bandcamp · {name}"
    return None


def queue(changes: list[dict]) -> None:
    req = urllib.request.Request("http://127.0.0.1:8765/changes", method="POST",
                                 data=json.dumps({"changes": changes}).encode(),
                                 headers={"Content-Type": "application/json",
                                          "X-TagSync-Token": TOKEN.read_text().strip()})
    with urllib.request.urlopen(req, timeout=30) as r:
        print("bridge:", r.read().decode())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--report", default="labels_report.json")
    args = ap.parse_args()

    labels = known_labels()
    match = matcher(labels)
    from pyrekordbox import Rekordbox6Database
    db = Rekordbox6Database()
    try:
        todo = [{"title": c.Title or "", "artist": c.ArtistName or ""}
                for c in db.get_content() if not (c.LabelName or "").strip() and c.Title]
    finally:
        db.close()
    print(f"{len(todo)} morceaux sans label · {len(labels)} labels dans ta liste", flush=True)

    report, changes = [], []
    for i, t in enumerate(todo, 1):
        # Bandcamp first (labels host their releases there), Deezer if that gives nothing from your list.
        found, ours = None, None
        for source in (bandcamp_label, deezer_label):
            hit = source(t["artist"], t["title"])
            if hit and match(hit[0]):
                found, ours = hit, match(hit[0])
                break
            found = found or hit
        report.append({**t, "found": found[0] if found else None, "via": found[1] if found else None,
                       "label": ours})
        if ours:
            changes.append({"title": t["title"], "artist": t["artist"], "label": ours, "source": "mac"})
        print(f"[{i}/{len(todo)}] {'✓ ' + ours if ours else ('· ' + found[0] if found else '–')}  "
              f"{t['artist']} – {t['title']}", flush=True)

    Path(args.report).write_text(json.dumps(report, indent=1, ensure_ascii=False))
    print(f"\n{len(changes)} label(s) de ta liste trouvés · "
          f"{sum(1 for r in report if r['found'])} labels trouvés au total")
    if changes and not args.dry_run:
        queue(changes)


if __name__ == "__main__":
    sys.exit(main())
