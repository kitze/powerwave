# PowerWave

Native macOS studio audio mixer and vocal chain replacing Elgato Wave Link — built with **Swift 6**, **lock-free C11 DSP**, a **custom CoreAudio HAL virtual driver**, a **C++17 VST3 host**, **native CoreAudio Process Taps**, and a **50-tool MCP server**.

Apple Silicon native (**macOS 15+**), ~30 MB RAM, and **3.7 ms Monitor latency** at `48 kHz / 64 frames` (`2.67 ms` raw round-trip + `1.0 ms` ClipGuard limiter lookahead).

---

## Download

- **Latest macOS (Apple Silicon) DMG:** [releaseflow.net/kitze/powerwave/download/darwin?arch=arm64](https://releaseflow.net/kitze/powerwave/download/darwin?arch=arm64)
- **Releases & Appcast:** [releaseflow.net/kitze/powerwave](https://releaseflow.net/kitze/powerwave)

---

## Highlights

- **Liquid Glass × GarageBand UI (`Studio · Voice Lab`)**
  Frameless dark graphite console with unified `Studio` and `Voice Lab` tabs, a permanently visible horizontally scrollable dual-mix channel deck, and a rightmost dashed `+ Add Channel` lane.
- **Wave Link-Style Dual Mix Controls (Headphones vs Stream)**
  Independent **Monitor (Headphones)** and **Stream** faders and mutes per channel with **relative-delta Link/Unlink** — linking locks the dB offset between your ears and your audience instead of snapping both faders equal.
- **Per-Channel Monitor Tap Modes**
  Choose `Raw` (`2.67 ms`), `DSP Only` (`3.7 ms`), `Low-Latency Plugins` (`≤ 5 ms`), or `Full` per channel so headphone monitoring skips high-latency plugins like Apple Neural Engine **`AUSoundIsolation`** (`76 ms`) while **`PowerWave MicFX`** and **`PowerWave Stream`** keep the full chain.
- **Lock-Free C11 Studio DSP (`Sources/CVoxDSP`)**
  - Mono-to-centered-stereo input selector (fixes single-channel interface inputs like Scarlett Ch 1 left-only; supports secondary line inputs for hardware processors)
  - 24 dB/oct Butterworth High-Pass Filter (`80 Hz` default)
  - Smart hysteresis Noise Gate / downward expander
  - 4-band RBJ Parametric EQ with real-time 2048-pt Accelerate `vDSP` FFT spectrum analyzer & draggable nodes
  - Zipper-free split-band dynamic De-Esser
  - Soft-knee broadcast vocal Compressor
  - `1.0 ms` lookahead true-peak brickwall Limiter (**ClipGuard**)
  - ITU-R BS.1770 K-weighted LUFS, true peak (dBTP), and RMS metering
  - Adaptive PI clock-drift SPSC ring buffer (`vox_ring_read_add_adaptive`) for multi-clock stability across USB mics, wireless headphones, and virtual HAL outputs
- **8-Stage Signal Chain with Pro-Audio Glyphs**
  Voice Isolation, Input & HPF, Noise Gate, 4-Band EQ, De-Esser, Compressor, ClipGuard Limiter, and AU/VST3 insert slots — all collapsible right under the live spectrum and 5 smart knobs.
- **40 Transparent Hardware Cutouts & 3-Step Setup Wizard**
  Bundled studio-rendered transparent RGBA PNGs (`4.8 MB`) covering **20 popular microphones** and **20 audio interfaces** (10 Focusrite + 10 creator/studio interfaces), with USB/CoreAudio auto-detection, a Studio Rig Hero card (`Mic → Interface`), and a 3-step first-run **Setup Rig** wizard with live mic check and HAL driver check.
- **Multi-App CoreAudio Process Taps**
  Combine multiple apps into a single mixer strip (e.g., `Music` = Spotify + Apple Music, `Comms` = Discord + Zoom + Slack) using `CATapDescription(stereoMixdownOfProcesses:)` with real macOS app icons.
- **Audio Unit (`.component`) & VST3 (`.vst3`) Hosting**
  Hosts Apple **`AUSoundIsolation`** (`aufx/vois/appl`), Elgato Marketplace AUs, and third-party AU/VST3 plugins with native Cocoa editor windows and persisted `fullState` / `IBStream` snapshots.
- **Voice Lab — Persistent Takes & Live Preset Auditioning**
  Every take saves automatically to `~/Library/Application Support/PowerWave/TestRecordings/<timestamp>_<id>/` as synchronized 24-bit stereo PCM `raw.wav`, `processed.wav`, and `snapshot.json`. Inspect synchronized dual waveforms, scrub and loop playback, re-audition saved `raw.wav` takes live through different presets, and apply to your live mic with one-click Undo.
- **Custom CoreAudio HAL Virtual Audio Driver (`driver/`)**
  Full-duplex in-`coreaudiod` virtual devices exposing **`PowerWave MicFX`** and **`PowerWave Stream`**, with bundled version checking and privileged install/update/uninstall from Settings (`⌘,`) or `./Scripts/install-driver.sh`.
- **50-Tool MCP Server & Local Control API**
  Streamable HTTP MCP endpoint at `http://127.0.0.1:48955/mcp` (always authenticated via Bearer token stored with mode `0600` at `~/Library/Application Support/PowerWave/mcp-token`) plus the bundled **`powerwave-mcp`** stdio bridge and local REST/WebSocket control server (`127.0.0.1:48955`) for Stream Deck / Freedeck integration.
- **5-Tab Settings (`⌘,`) & Sparkle 2 Auto-Updates**
  Dedicated `General · Audio · Driver · Integrations · Voice Lab` tabs with `32`–`512` buffer sizing, MCP token copy/rotation, Voice Lab retention, and signed Sparkle 2 updates via ReleaseFlow.

---

## Local Control & MCP API

Strictly bound to loopback (`127.0.0.1:48955` Stable, `127.0.0.1:48956` Dev):

- `GET /api/state` — Live engine state, channels, meters, driver status, latency breakdown, and hardware detection
- `GET /api/voice-lab/recordings` & `GET /api/voice-lab/recordings/:id` — Persistent take metadata and WAV/JSON paths
- `POST /api/action` — Local control actions (also available over WebSocket)
- `POST /mcp` & `GET /mcp` — **50-tool** Streamable HTTP MCP server (`Authorization: Bearer <token>`)

```bash
powerwave-mcp
```

`powerwave-mcp` automatically loads `~/Library/Application Support/PowerWave/mcp-token` (override with `POWERWAVE_MCP_TOKEN`, `POWERWAVE_MCP_TOKEN_FILE`, or `POWERWAVE_PORT`).

---

## Requirements

- macOS 15.0 or newer (Apple Silicon `arm64`)
- Xcode Command Line Tools (Swift 6 + Clang)

## Build, Test & Install from Source

```bash
# Run the test suite
swift test

# Fast local ad-hoc app + HAL driver build
./Scripts/build-all.sh

# Optional: install PowerWaveAudio.driver into /Library/Audio/Plug-Ins/HAL/
./Scripts/install-driver.sh

# Build a packaged release (add --ad-hoc / --skip-notarize for local builds)
./Scripts/build-release.sh ./build/release --version 1.4.0 --ad-hoc
```

Dev builds (`--dev`) stay completely isolated from Stable:

- **Stable:** `io.kitze.powerwave`, `~/Library/Application Support/PowerWave/`, port `48955`, Sparkle 2 updates enabled
- **Dev:** `io.kitze.powerwave.dev`, `~/Library/Application Support/PowerWave Dev/`, port `48956`, Sparkle disabled

## Credits & Companion Integrations

- Stream Deck / Freedeck plugin source in `freedeck-plugin/` (`ws://127.0.0.1:48955`)
- Automatic updates via [Sparkle 2](https://sparkle-project.org/)

## License

MIT — see [LICENSE](LICENSE).
