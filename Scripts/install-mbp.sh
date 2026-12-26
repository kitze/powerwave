#!/bin/bash
# Safely install a built VoxCore.app archive onto MacBook Pro with backup & rollback.
# Usage: Scripts/install-mbp.sh <path-to-VoxCore-zip> [ssh-host]
set -euo pipefail

ZIP_PATH="${1:?usage: Scripts/install-mbp.sh <zip-path> [ssh-host]}"
MBP_HOST="${2:-mbp}"
[ -f "$ZIP_PATH" ] || { echo "missing zip: $ZIP_PATH" >&2; exit 1; }

if command -v shasum >/dev/null 2>&1; then
    SHA="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
else
    SHA="$(sha256sum "$ZIP_PATH" | awk '{print $1}')"
fi
STAGE="/tmp/voxcore-install-$$"

echo "Transferring $(basename "$ZIP_PATH") (sha256: ${SHA:0:12}...) to $MBP_HOST..."
ssh -o BatchMode=yes "$MBP_HOST" "mkdir -p '$STAGE'"
scp -q "$ZIP_PATH" "$MBP_HOST:$STAGE/VoxCore.zip"

ssh -o BatchMode=yes "$MBP_HOST" bash -s -- "$STAGE" "$SHA" <<'REMOTE'
set -euo pipefail
STAGE="$1"
EXPECTED_SHA="$2"
ACTUAL_SHA="$(shasum -a 256 "$STAGE/VoxCore.zip" | awk '{print $1}')"
[ "$ACTUAL_SHA" = "$EXPECTED_SHA" ] || { echo "checksum mismatch!" >&2; exit 1; }

ditto -xk "$STAGE/VoxCore.zip" "$STAGE/unpacked"
NEW_APP="$STAGE/unpacked/VoxCore.app"
[ -d "$NEW_APP" ] || { echo "VoxCore.app missing from archive" >&2; exit 1; }

BUNDLE_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$NEW_APP/Contents/Info.plist")"
[ "$BUNDLE_ID" = "com.kitze.voxcore" ] || { echo "refusing non-Stable bundle id: $BUNDLE_ID" >&2; exit 1; }

TARGET="/Applications/VoxCore.app"
BACKUP_DIR="$HOME/Library/Application Support/VoxCore/Backups"
BACKUP=""

# Stop running VoxCore gracefully (exact bundle path only)
if pgrep -f "/Applications/VoxCore.app/Contents/MacOS/VoxCore" >/dev/null 2>&1; then
    osascript -e 'tell application id "com.kitze.voxcore" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6; do
        pgrep -f "/Applications/VoxCore.app/Contents/MacOS/VoxCore" >/dev/null 2>&1 || break
        sleep 0.5
    done
    pkill -f "/Applications/VoxCore.app/Contents/MacOS/VoxCore" >/dev/null 2>&1 || true
fi

if [ -d "$TARGET" ]; then
    mkdir -p "$BACKUP_DIR"
    BACKUP="$BACKUP_DIR/VoxCore-$(date +%Y%m%d-%H%M%S).app"
    mv "$TARGET" "$BACKUP"
fi

if ! mv "$NEW_APP" "$TARGET"; then
    [ -n "$BACKUP" ] && mv "$BACKUP" "$TARGET"
    echo "failed to move new app into /Applications, rolled back" >&2
    exit 1
fi

# Install voxcore-mcp symlink into ~/.local/bin
if [ -x "$TARGET/Contents/MacOS/voxcore-mcp" ]; then
    mkdir -p "$HOME/.local/bin"
    ln -sfn "$TARGET/Contents/MacOS/voxcore-mcp" "$HOME/.local/bin/voxcore-mcp"
fi

# Update Freedeck .sdPlugin copy if Freedeck Plugins dir exists
SD_BUNDLED="$TARGET/Contents/Resources/com.kitze.voxcore.sdPlugin"
SD_DEST="$HOME/Library/Application Support/Freedeck/Plugins/com.kitze.voxcore.sdPlugin"
if [ -d "$SD_BUNDLED" ] && [ -d "$(dirname "$SD_DEST")" ]; then
    rm -rf "$SD_DEST"
    ditto "$SD_BUNDLED" "$SD_DEST"
    chmod +x "$SD_DEST/bin/plugin" 2>/dev/null || true
fi

# Relaunch VoxCore
open -a "$TARGET"
sleep 2.0
if ! pgrep -f "/Applications/VoxCore.app/Contents/MacOS/VoxCore" >/dev/null 2>&1; then
    echo "VoxCore failed to stay running, rolling back..." >&2
    rm -rf "$TARGET"
    [ -n "$BACKUP" ] && mv "$BACKUP" "$TARGET" && open -a "$TARGET"
    exit 1
fi

rm -rf "$STAGE"
echo "INSTALLED_OK=1"
echo "BACKUP_PATH=${BACKUP:-none}"
plutil -p "$TARGET/Contents/Info.plist" | grep -E "CFBundleShortVersionString|BuildCommit|SUFeedURL" || true
pgrep -fl "/Applications/VoxCore.app/Contents/MacOS/VoxCore"
curl -sf http://127.0.0.1:48955/api/state | head -c 400 || true
echo ""
REMOTE
