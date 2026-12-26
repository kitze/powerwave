#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
SRC="$ROOT/build/PowerWaveAudio.driver"
if [ ! -d "$SRC" ]; then
  echo "Driver not built yet — running Scripts/build-all.sh..."
  "$ROOT/Scripts/build-all.sh"
fi

echo "Installing PowerWaveAudio.driver into /Library/Audio/Plug-Ins/HAL/ (requires admin password)..."
sudo mkdir -p /Library/Audio/Plug-Ins/HAL
sudo rm -rf /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver
sudo ditto "$SRC" /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver
sudo chown -R root:wheel /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver
sudo chmod -R 755 /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver
if ! sudo codesign --verify --deep --strict /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver >/dev/null 2>&1; then
  sudo codesign --force --deep --sign - /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver
fi
sudo killall -9 coreaudiod
sleep 1.5
echo "Installed! Verifying CoreAudio devices:"
system_profiler SPAudioDataType | grep -A 6 -E 'PowerWave MicFX|PowerWave Stream' || true
