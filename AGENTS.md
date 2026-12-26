# AGENTS.md — PowerWave

Native macOS Swift 6 / C11 / C++17 studio audio mixer & vocal chain replacing Elgato Wave Link.

## Architecture
- `Sources/CVoxDSP/` — Lock-free C11 studio DSP (24 dB/oct Butterworth HPF, hysteresis gate, 4-band RBJ EQ, zipper-free split-band de-esser, soft-knee compressor, lookahead ClipGuard limiter, ITU-R BS.1770 LUFS, 2048-pt Accelerate `vDSP` FFT, adaptive clock-drift SPSC ring buffer).
- `Sources/CVST3Host/` — Minimal self-contained C++17 VST3 ABI host (scanning, stereo Float32 processing, `IBStream` component/controller state persistence, `IEditController` parameter enumeration, native `NSView` UI embedding).
- `Sources/VoxCore/` (`VoxCoreCore` library target) — CoreAudio device/reconnect manager, native macOS Process Taps, AU/VST3 plugin host (`AUSoundIsolation` busses enabled + `0..100` wet/dry calibration + `fullState` persistence), Voice Lab 24-bit WAV recorder/analyzer/store/live-waveform/real-time-preset-audition engine, local HTTP/WebSocket + 50-tool MCP control server, HAL driver installer/version checker, and frameless Liquid Glass × GarageBand SwiftUI console (`Studio · Voice Lab` + Wave Link dual-mix strips).
- `Sources/VoxCoreApp/` (`PowerWave` executable target) — `@main` app entry point & Sparkle 2 `AppUpdater` (gated OFF in `DEBUG` and Dev builds).
- `Sources/VoxCoreMCP/` (`powerwave-mcp` executable target) — stdio-to-HTTP JSON-RPC 2.0 MCP bridge proxying to `http://127.0.0.1:<port>/mcp`.
- `Tests/VoxCoreTests/` — Unit tests for DSP (including adaptive clock-drift ring + zipper-free de-esser), monitor tap modes, 50-tool MCP server, Voice Lab WAV/BS.1770/history/diff/audition/96kHz, hardware libraries, persistence/storage/driver status, and `AUSoundIsolation`.
- `driver/` — CoreAudio `AudioServerPlugIn` HAL virtual audio driver (`PowerWave MicFX` & `PowerWave Stream`).

## Dev vs Stable Separation
- Stable: `io.kitze.powerwave`, data in `~/Library/Application Support/PowerWave/`, control port `48955`, Sparkle feed `https://releaseflow.net/kitze/powerwave/sparkle/appcast.xml`.
- Dev (`--dev`): `io.kitze.powerwave.dev`, data in `~/Library/Application Support/PowerWave Dev/`, control port `48956`, zero Sparkle feed/UI. Includes one-click "Import Stable Config" in Settings.

## Persistent Voice Lab Recordings & REST / MCP API
- Each take saves to `<AppSupport>/TestRecordings/<YYYY-MM-DD_HH-mm-ss>_<6hex>/`:
  - `raw.wav` (24-bit stereo PCM, pre-DSP)
  - `processed.wav` (24-bit stereo PCM, post-DSP + AU/VST3)
  - `snapshot.json` (hardware, routing, full DSP params, plugin chain + readable params + state blobs, raw/processed metrics)
- Local HTTP & Streamable HTTP MCP API (strictly bound to loopback `127.0.0.1:48955` Stable / `48956` Dev):
  - `GET /api/state`
  - `GET /api/voice-lab/recordings` & `GET /api/voice-lab/recordings/:id`
  - `POST /api/action`
  - `GET /mcp` & `POST /mcp` (always requires `Authorization: Bearer <token>` from `<AppSupport>/mcp-token`, mode `0600`). `powerwave-mcp` auto-loads that token file.
- Per-channel **Monitor Tap Mode** (`raw`, `dspOnly`, `lowLatencyPlugins` ≤5 ms, `full`) lets headphone monitoring skip high-latency plugins like `AUSoundIsolation` (76 ms) while `PowerWave MicFX` & `PowerWave Stream` keep the full chain.

## Build, Test & Packaging (Apple Silicon macOS 15+)
- Run tests: `swift test`
- Fast local build: `Scripts/build-all.sh`
- Fast Dev build: `Scripts/build-release.sh /tmp/powerwave-dev --dev --ad-hoc --version 1.4.0-dev`
- Signed Stable release build: `Scripts/build-release.sh OUTPUT_DIR --version X.Y.Z [--skip-notarize]`
- GitHub mirror: `https://github.com/kitze/powerwave.git` (GitHub Actions stays OFF; builds run on a self-hosted Apple Silicon runner).
