#!/bin/bash
# Install the TagSync bridge so macOS starts it by itself when the iPhone connects.
#
#   ./install_bridge.sh            install or update (run again after changing the bridge)
#   ./install_bridge.sh --uninstall
#
# Nothing runs until the phone connects: launchd listens on port 8765 and advertises the
# Mac on Bonjour, starts the bridge on the first connection, and the bridge quits after
# 10 minutes without activity (once nothing is waiting to be written to Rekordbox).
#
# The bridge is copied to ~/Library/Application Support/TagSync because background
# processes are not allowed to read ~/Documents (macOS privacy protection).
set -euo pipefail

LABEL="com.tagsync.bridge"
PORT=8765
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Library/Application Support/TagSync"
LOGDIR="$HOME/Library/Logs/TagSync"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [[ "${1:-}" == "--uninstall" ]]; then
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    echo "Uninstalled. Your token, history and backups are kept in: $DEST/data"
    exit 0
fi

# A python3 that has pyrekordbox (override with PYTHON=/path/to/python3 ./install_bridge.sh)
PY="${PYTHON:-$(command -v python3)}"
if ! "$PY" -c "import pyrekordbox" 2>/dev/null; then
    echo "[Error] $PY can't import pyrekordbox. Run: $PY -m pip install pyrekordbox mutagen"
    exit 1
fi
PY="$("$PY" -c 'import sys; print(sys.executable)')"

# Stop a bridge started by hand (Ctrl+C equivalent) so the port is free.
if pgrep -f "tagsync_bridge.py" >/dev/null && ! pgrep -f "tagsync_bridge.py --launchd" >/dev/null; then
    echo "Stopping the bridge you started by hand…"
    pkill -INT -f "tagsync_bridge.py" || true
    sleep 2
fi

mkdir -p "$DEST/data" "$LOGDIR" "$HOME/Library/LaunchAgents"
cp "$SRC/tagsync_bridge.py" "$SRC/rekordbox_import_tags.py" "$SRC/tagsync_to_itunes.py" "$DEST/"

# First install: keep the same token (no need to retype it on the phone), queue and history.
for f in bridge_token.txt bridge_queue.json bridge_history.json; do
    if [[ ! -e "$DEST/data/$f" && -e "$SRC/../data/$f" ]]; then
        cp -p "$SRC/../data/$f" "$DEST/data/$f"
    fi
done

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$PY</string>
        <string>-u</string>
        <string>$DEST/tagsync_bridge.py</string>
        <string>--launchd</string>
        <string>--idle-exit</string>
        <string>10</string>
    </array>
    <key>WorkingDirectory</key>
    <string>$DEST</string>
    <key>Sockets</key>
    <dict>
        <key>Listener</key>
        <dict>
            <key>SockServiceName</key>
            <string>$PORT</string>
            <key>SockFamily</key>
            <string>IPv4</string>
            <key>Bonjour</key>
            <string>tagsync</string>
        </dict>
    </dict>
    <key>StandardOutPath</key>
    <string>$LOGDIR/bridge.log</string>
    <key>StandardErrorPath</key>
    <string>$LOGDIR/bridge.log</string>
</dict>
</plist>
EOF

# Replace a previous install. bootout returns before the old bridge has exited, and
# bootstrapping while it is still around fails with "5: Input/output error".
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
for _ in $(seq 1 30); do
    launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || break
    sleep 0.5
done
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "TagSync bridge installed — it starts by itself when the iPhone syncs."
echo "  Token for the app : $(cat "$DEST/data/bridge_token.txt" 2>/dev/null || echo '(created on first sync, see log)')"
echo "  Data & backups    : $DEST/data"
echo "  Log               : $LOGDIR/bridge.log"
echo "  Uninstall         : $0 --uninstall"
