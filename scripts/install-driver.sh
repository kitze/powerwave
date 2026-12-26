#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
SRC="$ROOT/build/VoxCoreAudio.driver"
if [ ! -d "$SRC" ]; then
  echo "Driver not built yet — running scripts/build-all.sh..."
  "$ROOT/scripts/build-all.sh"
fi

echo "Installing VoxCoreAudio.driver into /Library/Audio/Plug-Ins/HAL/ (requires admin password)..."
sudo mkdir -p /Library/Audio/Plug-Ins/HAL
sudo rm -rf /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver
sudo cp -R "$SRC" /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver
sudo chown -R root:wheel /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver
sudo chmod -R 755 /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver
sudo codesign --force --deep --sign - /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver
sudo killall -9 coreaudiod
sleep 1.5
echo "Installed! Verifying CoreAudio devices:"
system_profiler SPAudioDataType | grep -A 6 -E 'VoxCore MicFX|VoxCore Stream' || true
