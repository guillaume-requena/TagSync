# TagSync – Day-to-Day Workflow

TagSync is a two-way bridge between your Rekordbox library and your iPhone:

- **Rekordbox → iPhone**: Import BPM, key, playlists, and any text-based tags from your XML export.
- **iPhone → Rekordbox**: Export custom tags (Energy, Style, Components, Situation) and star ratings back to your Rekordbox XML as Comments.

---

## Prerequisites

```
Python 3.9+
pip install (no external deps — uses stdlib only)
```

All scripts live at the project root next to `rekordbox.xml`.

---

## One-time setup

### 1 — Export your Rekordbox XML

In Rekordbox:  
**Preferences → Advanced → rekordbox xml → Export**

Save the file in this project folder as `rekordbox.xml`.

### 2 — Run the import script

```bash
python3 rekordbox_import_tags.py --xml rekordbox.xml
```

The script automatically writes the files into the iCloud container folder:
`~/Library/Mobile Documents/iCloud~com~guillaume~tagsync/Documents/`

iCloud syncs them to your iPhone within seconds (no USB needed).

> **First-time only:** Xcode must have provisioned the iCloud container for the app.  
> Open the project in Xcode → select the *TagSync* target → *Signing & Capabilities* → confirm  
> the iCloud container `iCloud.com.guillaume.tagsync` is listed. Build & run once.  
> The `~/Library/Mobile Documents/iCloud~com~guillaume~tagsync/` folder will then exist on your Mac.

### 3 — Launch TagSync

Open the app. On first launch (or whenever a fresh import file is present) it automatically:
- Resolves Title + Artist → iPhone persistent IDs
- Imports BPM, key, and ratings into each track's tag store
- Creates or updates playlists, preserving any tracks you added manually on the phone

---

## Day-to-day: Rekordbox → iPhone

Run this whenever you add new tracks or update playlists in Rekordbox.

```bash
# 1. Export fresh XML from Rekordbox (same menu as above)

# 2. Re-run the import script — files go straight to iCloud, no USB needed
python3 rekordbox_import_tags.py --xml rekordbox.xml

# 3. Relaunch TagSync — it picks up the files from iCloud automatically
```

**What gets merged:**
- New tracks automatically available in all tracks list (iOS Music library)
- New or updated playlists synced (phone-only tracks preserved)
- Updated BPM / key / rating per track

**Note on deleted playlists:** If you swipe-delete a playlist in TagSync, it is added to a local blocklist and will *not* be re-created on the next import, even if it still exists in Rekordbox.  
To restore it, delete and re-create the playlist manually in TagSync.

---

## Day-to-day: iPhone → Rekordbox

Run this after a gig or tagging session where you want your phone edits in Rekordbox.

```bash
# 1. In TagSync, go to any track list → toolbar → ↑ Export button
#    Choose "Export CSV" and AirDrop / share it to your Mac.
#    Save as e.g. tagsync_export.csv in this folder.

# 2. Patch your Rekordbox XML with the tags
python3 rekordbox_sync.py \
  --csv tagsync_export.csv \
  --xml rekordbox.xml \
  --out rekordbox_tagged.xml

# 3. Import the patched XML back into Rekordbox
#    Rekordbox → File → Import Library → rekordbox_tagged.xml
#    (Rekordbox merges Comments / ratings without touching your cues)
```

Tags are written to the **Comments** field by default, formatted as:
```
[Energy] High Energy  |  [Style] Dark  |  [Situation] Peak Time
```

---

## File reference

| File | Description |
|------|-------------|
| `rekordbox.xml` | Your Rekordbox XML export (not committed to git) |
| `tagsync_import.json` | Tracks import file — copy to iPhone |
| `tagsync_playlists_import.json` | Playlists import file — copy to iPhone |
| `rekordbox_import_tags.py` | Generates the two import files from `rekordbox.xml` |
| `rekordbox_sync.py` | Writes phone tags back into `rekordbox.xml` → `rekordbox_tagged.xml` |
| `rekordbox_import_tags.py` | Reads Rekordbox XML, outputs import JSON files |
| `rekordbox_export_tags.py` | Reads TagSync export CSV, produces a summary / validation report |

---

## Tips

- **New tracks in Music app but not in TagSync?** Pull-to-refresh (or force-quit and relaunch) to re-query the iOS Music library.
- **Playlist shows "Removed from Rekordbox version"** — the track was in the XML before but not in the latest import. Swipe left to restore or leave it dimmed.
- **Warning triangle in toolbar** — tap it to see library issues: duplicate tracks (same title + artist appearing twice in Music), iCloud-only files that may not play offline, or duplicate persistent IDs.
- **BPM shown as 0?** — Rekordbox doesn't export BPM via the Music app sync. Run `rekordbox_import_tags.py` and import the JSON to populate BPM in TagSync.
- **Key badges missing?** — Same as BPM: comes from the Rekordbox XML import, not from the Music app.
