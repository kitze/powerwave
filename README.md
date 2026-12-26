# VoxCore

Ultra-low-latency native macOS Wave Link alternative built with **Swift 6 + Lock-Free C11 DSP + Custom CoreAudio HAL Driver + C++17 VST3 Host + Native macOS CoreAudio Process Taps + Freedeck Plugin**.

## Architecture

- **Zero Electron / Zero QtWebEngine / Zero Rogue Amoeba**: Pure ARM64 native app (~30 MB RAM vs Wave Link's 320+ MB, ~2.7–5.3 ms latency vs Wave Link's 100 ms).
- **Lock-Free C11 Studio DSP (`Sources/CVoxDSP`)**:
  - Multi-channel selector (fixes Scarlett 4i4 Ch 1 left-only mono → centered stereo; supports Rear Line In 3 for dbx 286s).
  - 24 dB/oct Butterworth High-Pass Filter (80 Hz default — removes SM7B sub-70 Hz desk/boom rumble).
  - Smart Hysteresis Noise Gate / Downward Expander.
  - 4-Band RBJ Parametric EQ with 60fps 2048-pt Accelerate `vDSP` FFT spectrum & draggable EQ nodes.
  - Split-Band Dynamic De-Esser.
  - Soft-Knee Broadcast Vocal Compressor + Lookahead True-Peak Brickwall Limiter ("ClipGuard").
  - ITU-R BS.1770 K-weighted Momentary LUFS + True Peak + RMS metering.
- **Full Audio Unit (`.component`) + VST3 (`.vst3`) Hosting**:
  - Hosts all Elgato Marketplace AU plugins (including standalone Voice Focus AU), Apple Neural Engine **`AUSoundIsolation`** (`aufx/vois/appl`), and third-party AU/VST3 plugins with native Cocoa UI windows.
- **Native macOS 26+ CoreAudio Process Taps (`ProcessTapCapture.swift`)**:
  - Taps individual apps (`Spotify`, `Freedeck`, `Chrome`, `Discord`, etc.) by `bundleIDs` with `isProcessRestoreEnabled = true` and `.mutedWhenTapped`.
- **Custom CoreAudio HAL Virtual Audio Driver (`driver/VoxCoreAudioDriver.c`)**:
  - Full-duplex in-`coreaudiod` loopback devices: **`VoxCore MicFX`** and **`VoxCore Stream`**.
  - Install with 1 click inside **Settings → Install Driver** or run `./Scripts/install-driver.sh`.
- **Freedeck Plugin (`freedeck-plugin/com.kitze.voxcore.sdPlugin`)**:
  - Installed automatically to `~/Library/Application Support/Freedeck/Plugins/com.kitze.voxcore.sdPlugin`.
  - Connects live over WebSocket (`ws://127.0.0.1:48955`) with dynamic SVG keypad icons and Stream Deck+ touch-strip dials.

## Build & Install

```bash
./Scripts/build-all.sh
./Scripts/install-driver.sh   # optional 1-time sudo to expose VoxCore MicFX & VoxCore Stream
./Scripts/install-mbp.sh build/release/VoxCore-1.1.0-mac-arm64.zip
```
