# TagSync

TagSync is a two-way bridge between your Rekordbox library and your iPhone — tag, rate and organise tracks on the go, then sync everything back to Rekordbox.

---

## Prerequisites

```
Python 3.9+   (no external dependencies for most scripts)
pip install pyrekordbox mutagen   # for direct DB write + label sync
```

All scripts live at the project root. All data files go in the `data/` folder next to them.

---

## One-time setup

### 1. Export your Rekordbox XML

In Rekordbox: **Preferences → Advanced → rekordbox xml → Export**

Save the file as `data/rekordbox.xml`.

### 2. Run the import script

```bash
python3 rekordbox_import_tags.py --xml data/rekordbox.xml
```

This generates two files in `data/`:
- `tagsync_import.json` — BPM, key, star rating per track
- `tagsync_playlists_import.json` — your full playlist tree

### 3. Copy files to your iPhone

1. Connect your iPhone
2. Open **Finder → your iPhone → Files → TagSync**
3. Drag both JSON files into the TagSync folder
4. Force-quit and relaunch TagSync

The app detects the import files on launch and automatically:
- Matches tracks by Title + Artist → resolves to iPhone persistent IDs
- Imports BPM, key and rating per track
- Creates or updates playlists (preserving any tracks you added manually on the phone)

---

## Day-to-day: Rekordbox → iPhone

**Run this whenever you update your library or playlists in Rekordbox.**

```bash
# 1. Export fresh XML from Rekordbox (same menu as above) → save as data/rekordbox.xml

# 2. Regenerate the import files
python3 rekordbox_import_tags.py --xml data/rekordbox.xml

# 3. Copy both JSON files to iPhone via Finder → TagSync files folder

# 4. Force-quit and relaunch TagSync
```

**What gets updated:**
- New or updated playlists (phone-only tracks preserved)
- BPM / key / rating per track

---

## Day-to-day: iPhone → Rekordbox

**Run this after a tagging session when you want your phone edits back in Rekordbox.**

### 1. Export the CSV from TagSync

In the app, open any track list → tap the **↑ export button** in the toolbar → **Share CSV via AirDrop / Files** → AirDrop to your Mac.

Save the file as **`data/tagsync_export.csv`**.

### 2a. Write My Tags directly into Rekordbox (recommended)

> ⚠️ Close Rekordbox before running this.

```bash
python3 rekordbox_write_mytags.py --csv data/tagsync_export.csv
```

This writes directly into the Rekordbox SQLite database:
- **My Tags** — all tag assignments (Energy, Style, Components, Situation) appear instantly in Rekordbox
- **New tag values** — any tag you created on the phone that doesn't exist in Rekordbox yet is created automatically

Optional dry run to preview everything before touching the database:
```bash
python3 rekordbox_write_mytags.py --csv data/tagsync_export.csv --dry-run
```

Reopen Rekordbox — your My Tags will be there, no import needed.

### 2b. Write tags into Music.app (alternative path)

Keeps Rekordbox in sync via Music.app. Useful for Comments, ratings and genre.

```bash
python3 tagsync_to_itunes.py --csv data/tagsync_export.csv --xml data/rekordbox.xml
```

This updates each track in Music.app with:
- **Comments** — all tags in Rekordbox My Tag format: `/* High Energy / Dark / Peak Time */`
- **Star rating** — synced to Music.app's 0–100 scale
- **Genre** — only if you set a genre override on the iPhone
- **Label** — written as `TPUB` directly into the audio file (requires `--xml` to resolve file paths)

Then in Rekordbox: **select all tracks → right-click → Get Track Info from iTunes/Apple Music**

Optional dry run:
```bash
python3 tagsync_to_itunes.py --csv data/tagsync_export.csv --xml data/rekordbox.xml --dry-run
```

---

## Wi-Fi bridge (beta): sync without XML / AirDrop

`tagsync_bridge.py` is a small server on your Mac that reads and writes the Rekordbox
database directly. It replaces the XML export, the Finder copy and the AirDrop/CSV steps.

### On the iPhone

Tap the **⟳ sync button** in the Tracks toolbar. Enter the token once; the app finds your Mac
automatically (same Wi-Fi), or you can type its IP address. **Sync now**:

1. backs up your phone tags to **Files › TagSync › Backups** (last 20 kept),
2. sends your phone edits — added tags, removed Rekordbox tags, rating, genre, label
   (**Edits to send** shows exactly what will go out),
3. pulls tags, BPM, key and playlists back from Rekordbox.

Your phone edits are never overwritten by a pull: phone-added tags stay, a rating or
genre/label you changed on the phone wins over Rekordbox's value. The **first sync** is extra
careful — a tag the phone believes came from Rekordbox but Rekordbox doesn't have is kept and
sent to Rekordbox instead of deleted.

### On the Mac

**Install once, then forget it:**

```bash
./install_bridge.sh
```

Nothing runs in the background afterwards. macOS listens on port 8765 and advertises the Mac on
Bonjour; when the iPhone syncs, macOS starts the bridge by itself, and the bridge quits after
10 minutes without activity (after finishing any write still waiting for Rekordbox to close).

- The bridge is copied to `~/Library/Application Support/TagSync/` (background processes may not
  read `~/Documents`). Its token, queue, history and Rekordbox backups live in `data/` there.
- Log: `~/Library/Logs/TagSync/bridge.log`
- After changing `tagsync_bridge.py`, run `./install_bridge.sh` again to update the installed copy.
- Uninstall: `./install_bridge.sh --uninstall` (keeps the token, history and backups).

Switching between a test copy and the real library is safe: the app notices it is talking to a
different Rekordbox library and does a careful sync that keeps every phone edit and sends
whatever that library is missing.

Or run it by hand from a terminal (uninstall the on-demand version first, or use another `--port`):

```bash
python3 tagsync_bridge.py            # listens on port 8765, advertised on Bonjour as _tagsync._tcp
```

On startup it prints a **token**, which is also saved in `data/bridge_token.txt`.
Every endpoint except `/status` needs the header `X-TagSync-Token: <token>`.

| Endpoint | What it does |
|----------|--------------|
| `GET /status` | Is Rekordbox open? How many changes are pending? Result of the last write |
| `GET /library` | `tags` + `playlists` in the same format as the import JSON files, plus the real My Tags from the database and the catalog of available tags. Changes still waiting in the queue are already included, so the phone sees a consistent state |
| `POST /changes` | Queue phone edits: `{"changes":[{"title","artist","addTags":[{"category":"style","name":"Dark"}],"removeTags":[…],"rating":4,"genre":"Techno","label":"Intec"}]}` |
| `POST /apply` | Write the queue now (returns 409 if Rekordbox is open) |
| `GET /changes`, `GET /history` | Pending queue and past write results |

**Safety:**
- Reads are safe while Rekordbox is open.
- Writes are **queued and applied automatically within ~10 s of Rekordbox being closed**.
- Each write first backs up `master.db` to `data/backups/`, keeping the last 10 copies.

Unlike `rekordbox_write_mytags.py`, the bridge also **removes** tags and writes **rating**, **genre** and **label**.

**Music.app stays in step.** Right after each Rekordbox write, the bridge sets the same **rating**
and **genre** in Music.app and writes the **label** into the audio file (TPUB for MP3, Publisher for
M4A; WAV/AIFF labels are skipped and reported). So a later *Get Track Info from iTunes* in
Rekordbox, or the next Finder sync to the iPhone, doesn't bring back old values. Comments are
never touched. The first time, macOS asks to allow Terminal (or Python) to control Music.
Results are in `/history` under `music`. Turn it off with `--no-music`; it is always off with
`--db-dir`, because Music.app and the audio files are the real ones.
Tracks it can't match (by Title + Artist) are reported in `/history` and dropped from the queue.

To try it without touching your real library, copy `master.db` and `masterPlaylists6.xml`
from `~/Library/Pioneer/rekordbox/` into a folder, then run the command below. The bridge
prints the database it opened and refuses to start if it isn't the copy.

```bash
python3 tagsync_bridge.py --db-dir /path/to/copy --data-dir /path/to/scratch
```

---

## Mac app: browse, listen and build sets

`TagSyncMac` (target in `TagSync.xcodeproj`) is a macOS app that reads the Rekordbox library
through the bridge on the same Mac. Rekordbox doesn't need to be open.

- **Library**: every Rekordbox track with BPM, key (Camelot), genre, label, rating and My Tags.
  Search, plus filters by tag, genre, minimum rating, BPM range and keys compatible with the
  track playing.
- **Listening**: audio files are played straight from disk. Click ▶ (or just select a row: the
  "Écouter à la sélection" option, then ↑ ↓ to audition), tracks follow on automatically.
  Space = play/pause, ← → = ±10 s, 1–9 = jump to 10–90 %, ⌘← ⌘→ = previous/next track.
  Previews can start at 25/33/50 % (menu at the right of the player).
- **Sets**: "Nouveau set", then drag tracks onto it (or right-click › Ajouter à un set). Inside a
  set, drag rows to reorder and ⌫ to remove. Sets are written into the Rekordbox folder
  **TagSync**; other Rekordbox playlists are read-only (right-click › Copier dans Mes sets).
- **Rating and tags**: click the stars in the list, or use the panel on the right.
- **Menu bar**: the icon shows whether everything is written to Rekordbox; closing the window
  keeps TagSync there.

Writes follow the same rule as the iPhone: they are queued and written when Rekordbox is
closed, with a backup first. The iPhone sees sets and edits made on the Mac at its next sync.

Build: open `TagSync.xcodeproj`, pick the **TagSyncMac** scheme and run, or

```bash
xcodebuild -project TagSync.xcodeproj -target TagSyncMac -configuration Release build
```

The first time a track plays, macOS asks to let TagSync access your music: accept.

## File reference

| File | Description |
|------|-------------|
| `data/rekordbox.xml` | Your Rekordbox XML export (not committed to git) |
| `data/tagsync_import.json` | Track metadata import file — copy to iPhone via Finder |
| `data/tagsync_playlists_import.json` | Playlist import file — copy to iPhone via Finder |
| `data/tagsync_export.csv` | Tags exported from TagSync — AirDrop from iPhone, save here |
| `rekordbox_import_tags.py` | Rekordbox XML → import JSON files |
| `rekordbox_write_mytags.py` | TagSync CSV → Rekordbox My Tags (direct DB write) ✨ |
| `tagsync_to_itunes.py` | TagSync CSV → Music.app (comments, ratings, genre, label) |
| `tagsync_bridge.py` | Wi-Fi bridge: live Rekordbox library + queued writes (beta) |
| `rekordbox_sync.py` | TagSync CSV → patched Rekordbox XML (legacy alternative) |

---

## Tips

- **Deleted a playlist in TagSync by mistake?** Scroll to the bottom of the Playlists tab — a "Recently Deleted" section shows deleted Rekordbox playlists. Swipe left on a playlist or an entire folder to restore it.
- **Playlist shows "Removed from Rekordbox version"** — the track was in the XML before but not in the latest import. Swipe left on the track to restore it.
- **BPM / key showing as 0 or empty?** These come from the Rekordbox XML. Run `rekordbox_import_tags.py` and copy the JSON files to your iPhone.
- **New tracks not appearing in TagSync?** Force-quit and relaunch to re-query the iOS Music library.
- **Warning triangle in toolbar** — tap to see library issues: duplicate tracks, iCloud-only files that may not play offline, or duplicate persistent IDs.
