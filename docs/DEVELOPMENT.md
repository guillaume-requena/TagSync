# TagSync — development

## Layout

```
TagSync/              iPhone app (SwiftUI, iOS 16.4+), bundle id com.guillaume.tagsync
TagSyncMac/           Mac app (SwiftUI, macOS 26+, arm64), bundle id com.guillaume.tagsync.mac
TagSync.xcodeproj     both targets (TagSync, TagSyncMac)
bridge/               the bridge the Mac app embeds and runs
  tagsync_bridge.py     HTTP server on port 8765: reads Rekordbox, queues edits, writes them
  rekordbox_import_tags.py, tagsync_to_itunes.py   imported by the bridge
  install_bridge.sh     dev only: run the bridge from a system Python (see below)
scripts/
  build_embedded_python.sh   Python + pinned packages that ship inside TagSync.app
  make_dmg.sh                Release build → dist/TagSync.dmg
  fetch_artist_photos.py, fill_artwork.py, fill_labels.py   one-off library tools
  legacy/                    old XML / CSV workflow, kept for reference
design/               icons and their generator
```

## How it fits together

```
iPhone app ──Wi-Fi (Bonjour "tagsync", token)──┐
                                               ▼
Mac app ──HTTP localhost:8765──▶ tagsync_bridge.py ──pyrekordbox──▶ Rekordbox master.db
                                               └──AppleScript──▶ Music.app
```

- **Reads** go straight to the Rekordbox database (safe while Rekordbox is open).
- **Writes** (My Tags, label, playlists in the « TagSync » folder…) are queued in
  `bridge_queue.json` and applied only while Rekordbox is closed, after a backup of
  `master.db` (10 kept in `backups/`). Edits from the phone and the Mac that disagree
  become conflicts, resolved in the Mac app.
- The bridge runs as the LaunchAgent `com.tagsync.bridge`: launchd owns the socket and
  the Bonjour advert, starts the bridge on the first connection, and the bridge exits after
  10 minutes idle (never with writes pending).

### What TagSync.app carries

`Contents/Resources/python/` — python-build-standalone 3.11 (arm64) with the packages
pinned in `scripts/build_embedded_python.sh` (pyrekordbox, SQLAlchemy, sqlcipher3, mutagen…).
`Contents/Resources/bridge/` — the three files of `bridge/`.

The *Embed bridge and Python* build phase of TagSyncMac copies both in (it warns and skips
Python if `build/embedded-python` doesn't exist yet).

At launch, `BridgeInstaller.swift` writes `~/Library/LaunchAgents/com.tagsync.bridge.plist`
pointing at that Python and script, with `--data-dir ~/Library/Application Support/TagSync/data`,
and (re)loads it when the app moved or the bridge code changed (`TAGSYNC_BRIDGE_VERSION`).
It also refuses to run from a translocated / DMG copy and clears the quarantine flag on the
embedded Python. Python's bytecode cache goes to `~/Library/Caches/TagSync/pycache`
(`PYTHONPYCACHEPREFIX`) so nothing is written inside the signed bundle.

### Files

| Path | What |
|---|---|
| `~/Library/Application Support/TagSync/data/` | `bridge_token.txt` (iPhone code), `bridge_queue.json`, `bridge_history.json`, `tag_sections.json`, `labels.json`, `backups/` |
| `~/Library/Application Support/TagSync/artists/` | artist photos (`fetch_artist_photos.py`) |
| `~/Library/Application Support/TagSync/usb/` | last copy of each USB key's `export.pdb` + `<name>.json` (last plug-in), read by `USBKey.swift` |
| `~/Library/Logs/TagSync/bridge.log` | bridge log |
| `~/Library/LaunchAgents/com.tagsync.bridge.plist` | written by the app |

## Build

```bash
scripts/build_embedded_python.sh        # once (downloads Python + wheels, checks SHA256)
xcodebuild -project TagSync.xcodeproj -scheme TagSyncMac -configuration Debug \
    -derivedDataPath build/mac build
```

The iPhone app builds from Xcode (scheme TagSync) to your own device.

## Share the Mac app

```bash
scripts/make_dmg.sh                     # → dist/TagSync.dmg
```

Release build, arm64, signed ad hoc (no paid Apple account), so the first launch needs
« Ouvrir quand même » in System Settings › Privacy & Security (see README).
Bump `MARKETING_VERSION` for a new version.

## Working on the bridge

Run it by hand against a **copy** of the database, never the live one while testing writes:

```bash
python3 bridge/tagsync_bridge.py --db-dir /path/to/copy --data-dir /tmp/tagsync-test \
    --port 8799 --no-bonjour
```

Use the embedded Python (`build/embedded-python/python/bin/python3`) or any Python with
`pip install pyrekordbox mutagen`. `bridge/install_bridge.sh` installs the LaunchAgent with
a system Python instead of the app's (useful for a build without the embedded Python);
opening TagSync.app replaces it again.

Endpoints (token in the `X-TagSync-Token` header): `GET /status`, `GET /tracks`, `POST /changes`,
`POST /apply`, `POST /playlists`, `POST /tagdefs`, `POST /labels`… — see the docstring at the top of `tagsync_bridge.py`.

## Library tools (`scripts/`)

Run with a Python that has pyrekordbox / mutagen (`--dry-run` first):

- `fetch_artist_photos.py` — artist photos from Deezer for the Mac app's Artistes list.
- `fill_artwork.py` — adds missing covers to MP3s (another copy in the library, else
  Deezer / iTunes / Bandcamp, exact title match only). `--undo` removes them.
- `fill_labels.py` — fills empty labels from your label list (Bandcamp, Deezer), through
  the bridge queue.
