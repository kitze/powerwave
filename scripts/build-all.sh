#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD="$ROOT/build"
mkdir -p "$BUILD"

echo "==> 1. Compiling CoreAudio HAL Virtual Audio Driver (VoxCoreAudio.driver)..."
DRV_DIR="$BUILD/VoxCoreAudio.driver"
rm -rf "$DRV_DIR"
mkdir -p "$DRV_DIR/Contents/MacOS"
cp "$ROOT/driver/Info.plist" "$DRV_DIR/Contents/Info.plist"

clang -O3 -std=c11 -Wall -Wextra -dynamiclib \
  -arch arm64 \
  -framework CoreFoundation \
  -framework CoreAudio \
  -o "$DRV_DIR/Contents/MacOS/VoxCoreAudio" \
  "$ROOT/driver/VoxCoreAudioDriver.c"

codesign --force --deep --sign - "$DRV_DIR"
echo "    Built: $DRV_DIR"

echo "==> 2. Compiling VoxCore (Swift 6 + C11 DSP + C++17 VST3 Host)..."
cd "$ROOT"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/VoxCore"
echo "    Binary: $BIN_PATH"

echo "==> 3. Packaging VoxCore.app bundle..."
APP_DIR="$BUILD/VoxCore.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/VoxCore"
cp -R "$DRV_DIR" "$APP_DIR/Contents/Resources/VoxCoreAudio.driver"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>VoxCore</string>
    <key>CFBundleIdentifier</key>
    <string>com.kitze.voxcore</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VoxCore</string>
    <key>CFBundleDisplayName</key>
    <string>VoxCore</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>VoxCore processes your microphone (Shure SM7B / Scarlett 4i4) in real time with low-latency studio DSP and Audio Units.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>VoxCore uses native macOS CoreAudio Process Taps to route per-app audio (Spotify, Freedeck, Chrome) into Monitor and Stream mixes.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR"

echo "==> 4. Installing VoxCore.app to /Applications/VoxCore.app..."
rm -rf /Applications/VoxCore.app
cp -R "$APP_DIR" /Applications/VoxCore.app

echo "==> 5. Installing Freedeck Plugin (com.kitze.voxcore.sdPlugin)..."
SD_SRC="$ROOT/freedeck-plugin/com.kitze.voxcore.sdPlugin"
for icon in mic dial ane preset dsp output; do
  cp "$SD_SRC/icons/plugin.svg" "$SD_SRC/icons/$icon.svg"
done
chmod +x "$SD_SRC/bin/plugin"

FREEDECK_PLUGINS="$HOME/Library/Application Support/Freedeck/Plugins"
mkdir -p "$FREEDECK_PLUGINS"
rm -rf "$FREEDECK_PLUGINS/com.kitze.voxcore.sdPlugin"
cp -R "$SD_SRC" "$FREEDECK_PLUGINS/com.kitze.voxcore.sdPlugin"
chmod +x "$FREEDECK_PLUGINS/com.kitze.voxcore.sdPlugin/bin/plugin"

echo "==> DONE!"
echo "    App:             /Applications/VoxCore.app"
echo "    HAL Driver:      $DRV_DIR (click 'Install Driver' in VoxCore Settings or run scripts/install-driver.sh)"
echo "    Freedeck Plugin: $FREEDECK_PLUGINS/com.kitze.voxcore.sdPlugin"
