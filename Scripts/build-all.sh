#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD="$ROOT/build"
echo "==> Building VoxCore via Scripts/build-release.sh (fast local ad-hoc mode)..."
"$ROOT/Scripts/build-release.sh" "$BUILD/release" --ad-hoc --version "${VOXCORE_VERSION:-1.3.0}"

APP_DIR="$BUILD/release/VoxCore.app"
DRV_DIR="$APP_DIR/Contents/Resources/VoxCoreAudio.driver"
rm -rf "$BUILD/VoxCore.app" "$BUILD/VoxCoreAudio.driver"
ditto "$APP_DIR" "$BUILD/VoxCore.app"
ditto "$DRV_DIR" "$BUILD/VoxCoreAudio.driver"

echo "==> DONE!"
echo "    App:        $BUILD/VoxCore.app"
echo "    HAL Driver: $BUILD/VoxCoreAudio.driver (run Scripts/install-driver.sh or click 'Install/Update Driver' in Settings)"
echo "    Note: Use Scripts/install-mbp.sh <zip> to install safely onto MacBook Pro (never install dev builds into /Applications on Mac Studio)."
