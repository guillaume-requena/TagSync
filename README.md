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
| `rekordbox_sync.py` | TagSync CSV → patched Rekordbox XML (legacy alternative) |

---

## Tips

- **Deleted a playlist in TagSync by mistake?** Scroll to the bottom of the Playlists tab — a "Recently Deleted" section shows deleted Rekordbox playlists. Swipe left on a playlist or an entire folder to restore it.
- **Playlist shows "Removed from Rekordbox version"** — the track was in the XML before but not in the latest import. Swipe left on the track to restore it.
- **BPM / key showing as 0 or empty?** These come from the Rekordbox XML. Run `rekordbox_import_tags.py` and copy the JSON files to your iPhone.
- **New tracks not appearing in TagSync?** Force-quit and relaunch to re-query the iOS Music library.
- **Warning triangle in toolbar** — tap to see library issues: duplicate tracks, iCloud-only files that may not play offline, or duplicate persistent IDs.
