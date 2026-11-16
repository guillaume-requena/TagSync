#!/bin/bash
# Double-click to start the TagSync bridge on your REAL Rekordbox library.
# It quits by itself after 30 minutes without activity from the phone
# (after finishing any write still waiting for Rekordbox to close).
# Close this window or press Ctrl+C to stop it earlier.
cd "$(dirname "$0")" || exit 1
python3 tagsync_bridge.py --idle-exit 30
echo
read -n 1 -s -r -p "Bridge stopped. Press any key to close this window."
