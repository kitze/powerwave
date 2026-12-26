# AGENTS.md — VoxCore

Native macOS Swift 6 / C11 / C++17 audio studio & mixer replacing Elgato Wave Link for Kitze's SM7B → Focusrite Scarlett 4i4 → Arctis Nova Pro Wireless chain.

## Architecture
- `Sources/CVoxDSP/` — Lock-free C11 studio DSP (24 dB/oct Butterworth HPF, hysteresis gate, 4-band RBJ EQ, split-band de-esser, soft-knee compressor, lookahead ClipGuard limiter, ITU-R BS.1770 LUFS, 2048-pt Accelerate `vDSP` FFT, SPSC ring buffer).
- `Sources/CVST3Host/` — Minimal self-contained C++17 VST3 ABI host (scanning, stereo Float32 processing, `IBStream` component/controller state persistence, `IEditController` parameter enumeration, native `NSView` UI embedding).
- `Sources/VoxCore/` (`VoxCoreCore` library target) — CoreAudio device/reconnect manager, native macOS Process Taps, AU/VST3 plugin host (`AUSoundIsolation` busses enabled + `0..100` wet/dry calibration + `fullState` persistence), Voice Lab 24-bit WAV recorder/analyzer/store/live-waveform/real-time-preset-audition engine, local HTTP/WebSocket control server, HAL driver installer/version checker, and frameless Liquid Glass × GarageBand SwiftUI console (`Tone · Chain · Voice Lab` + Wave Link dual-mix strips).
- `Sources/VoxCoreApp/` (`VoxCore` executable target) — `@main` app entry point & Sparkle 2 `AppUpdater` (gated OFF in `DEBUG` and Dev builds).
- `Sources/VoxCoreMCP/` (`voxcore-mcp` executable target) — stdio-to-HTTP JSON-RPC 2.0 MCP bridge proxying to `http://127.0.0.1:<port>/mcp`.
- `Tests/VoxCoreTests/` — Unit tests for DSP (including adaptive clock-drift ring + zipper-free de-esser), monitor tap modes, 45-tool MCP server (incl. waveform & live preset audition), Voice Lab WAV/BS.1770/history/diff/audition/96kHz, persistence/storage/driver status, and `AUSoundIsolation`.
- `driver/` — CoreAudio `AudioServerPlugIn` HAL virtual audio driver (`VoxCore MicFX` & `VoxCore Stream`).
- `freedeck-plugin/` — Legacy Stream Deck / Freedeck `.sdPlugin` (`ws://127.0.0.1:48955`) and reference Swift client; promoted to standalone Swift 6 repo `freedeck-plugin-voxcore`.

## Canonical Checkouts & Privacy
- Linux workspace: `cachy:~/code/mine/voxcore`
- Apple Silicon build checkout: `kitzes-mac-studio:~/agent-work/repos/owned/voxcore`
- Forgejo primary (`origin`): `ssh://git@192.168.1.180:2224/kitze/voxcore.git` (**PRIVATE**)
- GitHub mirror (`github`): `https://github.com/kitze/voxcore.git` (**MUST remain `PRIVATE` with GitHub Actions OFF** — synced two-way via `forgejo-github-sync`).

## Dev vs Stable Separation
- Stable: `com.kitze.voxcore`, data in `~/Library/Application Support/VoxCore/`, control port `48955`, Sparkle feed `https://releaseflow.net/kitze/voxcore/sparkle/appcast.xml`.
- Dev (`--dev`): `com.kitze.voxcore.dev`, data in `~/Library/Application Support/VoxCore Dev/`, control port `48956`, zero Sparkle feed/UI. Includes one-click "Import Stable Config" in Settings.

## Persistent Voice Lab Recordings & REST API
- Each take saves to `<AppSupport>/TestRecordings/<YYYY-MM-DD_HH-mm-ss>_<6hex>/`:
  - `raw.wav` (24-bit stereo PCM, pre-DSP)
  - `processed.wav` (24-bit stereo PCM, post-DSP + AU/VST3)
  - `snapshot.json` (hardware, routing, full DSP params, plugin chain + readable params + state blobs, raw/processed Peak/dBTP/RMS/Integrated & Momentary LUFS/Floor/SNR/Sub-70Hz%, `hardwareVerdict`)
- Top-level `index.json` summarizes all takes and self-heals on load.
- Local HTTP & Streamable HTTP MCP API (strictly bound to loopback `127.0.0.1:48955` Stable / `48956` Dev):
  - `GET /api/state`
  - `GET /api/voice-lab/recordings`
  - `GET /api/voice-lab/recordings/:id`
  - `POST /api/action`
  - `GET /mcp` & `POST /mcp` (also accepts `/mcp/`, supports `Transfer-Encoding: chunked` and JSON-RPC batch arrays; `GET` with `Accept: text/event-stream` and `DELETE` return `405`). Always requires `Authorization: Bearer <token>` from `<AppSupport>/mcp-token` (`~/Library/Application Support/VoxCore/mcp-token` Stable / `VoxCore Dev/mcp-token` Dev, mode `0600`, auto-generated 64-char hex on first boot). `voxcore-mcp` auto-loads that token file (or `VOXCORE_MCP_TOKEN` / `VOXCORE_MCP_TOKEN_FILE`).
- Per-channel **Monitor Tap Mode** (`raw`, `dspOnly`, `lowLatencyPlugins` ≤5 ms, `full`) + independent Monitor volume/mute let wireless headphone monitoring skip high-latency plugins like `AUSoundIsolation` (76 ms) while `VoxCore MicFX` & `VoxCore Stream` keep the full chain.

## Build, Test & Packaging (Mac Studio Only)
- Run tests: `swift test`
- Fast Dev build (never copy into `/Applications` on Mac Studio):
  `Scripts/build-release.sh /tmp/voxcore-dev --dev --ad-hoc --version 1.1.0-dev`
- Launch Dev ephemerally on Mac Studio via MacPool (`almanac-v2` `macpool.apps.run` or `macapp run`), then always release (`macpool.apps.stop`). Never use raw `open -a`.
- Signed Stable release build:
  `Scripts/build-release.sh OUTPUT_DIR --version X.Y.Z [--skip-notarize]`
  Signs `Sparkle.framework`, `VoxCoreAudio.driver`, and `VoxCore.app` inside-out with Hardened Runtime (`com.apple.security.cs.disable-library-validation = true` required for 3rd-party AU/VST3 loading), notarizes/staples `.app` and `.dmg`, signs `.zip.sig` with `~/.config/voxcore-release/voxcore-sparkle-ed-private.key`.
- Safe personal install to MacBook Pro (backup + rollback):
  `Scripts/install-mbp.sh path/to/VoxCore-X.Y.Z-mac-arm64.zip [ssh-host]`
- CoreAudio HAL driver: `DriverInstaller` compares installed vs bundled `Info.plist` versions and preserves Developer ID signatures during install/update (only ad-hoc signs if signature verification fails).

## Releases
- `.forgejo/workflows/release.yml` runs strictly on the local self-hosted M5 Ultra Forgejo runner (`runs-on: m5-macos`, where `~/.config/voxcore-release/` holds the Sparkle Ed25519 key) — zero cloud GitHub Actions. Signed/notarized/Sparkle-signed assets publish to private GitHub `kitze/voxcore` for ReleaseFlow.
