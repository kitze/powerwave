#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD="$ROOT/build"
echo "==> Building PowerWave via Scripts/build-release.sh (fast local ad-hoc mode)..."
"$ROOT/Scripts/build-release.sh" "$BUILD/release" --ad-hoc --version "${POWERWAVE_VERSION:-1.4.0}"

APP_DIR="$BUILD/release/PowerWave.app"
DRV_DIR="$APP_DIR/Contents/Resources/PowerWaveAudio.driver"
rm -rf "$BUILD/PowerWave.app" "$BUILD/PowerWaveAudio.driver"
ditto "$APP_DIR" "$BUILD/PowerWave.app"
ditto "$DRV_DIR" "$BUILD/PowerWaveAudio.driver"

echo "==> DONE!"
echo "    App:        $BUILD/PowerWave.app"
echo "    HAL Driver: $BUILD/PowerWaveAudio.driver (run Scripts/install-driver.sh or click 'Install/Update Driver' in Settings)"
