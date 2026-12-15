# AudioStage

English | [简体中文](README_CN.md)

A minimalist, zero-driver macOS menu bar spatial audio engine and Audio Unit host for **all system audio**, **Apple Music**, and **video players** (formerly **MusicAUHost**).

Developed by **Gemini4neon** using 100% native Apple frameworks (`CoreAudio`, `AudioToolbox`, `AVFAudio`, `CoreAudioKit`, `AppKit`, `SwiftUI`) with zero third-party dependencies.

---

## Why AudioStage?

Running headphone calibration Audio Units (such as **AIAIAI TMA-2 EQ Machine** or Apple's **AUNBandEQ**) or HRTF spatial soundstage rendering across Apple Music, Infuse, IINA, and web browsers on macOS usually requires installing virtual audio drivers (BlackHole, Loopback, etc.) or running heavy always-on background daemons.

**AudioStage** uses macOS's native **Core Audio Process Tap** API to intercept all system audio or selected applications directly in memory—no virtual sound cards, zero background daemons, `0.0% CPU` auto-standby when idle, and instant hardware passthrough the moment you quit.

---

## Key Features

- **Universal Multi-Source Capture (`Source ▸`)**:
  - **`All System Audio`** (default) — captures system-wide audio via `CATapDescription(stereoGlobalTapButExcludeProcesses:)` with zero virtual drivers.
  - **`Exclude Calls`** — automatically excludes voice/video conferencing processes (FaceTime / `avconferenced`, Zoom, Teams, Tencent Meeting, Discord, Slack, Webex, etc.) from spatialization and EQ.
  - **Per-App Multi-Select** — choose any combination of running applications (Apple Music, Infuse, IINA, TV, Safari via automatic `WebKit.GPU` helper mapping, Chrome, Arc, Firefox, Spotify, etc.).
- **Decoupled Audio Unit Slot (`Plugin ▸`)**:
  - **`None`** — completely unloads any Audio Unit (`0` plugin overhead) for pure native spatial processing.
  - **Any Installed `aufx` Plugin** — enumerates all macOS Audio Unit Effects, prioritizes `AIAIAI: TMA-2 EQ Machine` if installed, persists each plugin's `fullState`, and opens its native UI (`requestViewController` with `AUGenericViewController` fallback) in a pinnable floating window.
- **Hybrid Spatial Audio Engine (`Spatial ▸`)**:
  - `Off`
  - `Nearfield` — BS2B (Chu Moy) crossfeed for natural speaker-like stereo imaging with flat 0.000 dB mono/bass response
  - `Surround 4.0` / `Surround 6.0` — BS2B Front paired with >160 Hz 4-stage Schroeder all-pass decorrelated Side/Rear channels rendered through Apple's `AUSpatialMixer` (`HRTFHQ`)
  - `Wide Envelopment` toggle for expanded rear ambience
- **Smart Sample Rate Arbitration (`Auto Sample Rate`)**:
  - **Apple Music active**: tracks exact lossless/Hi-Res track sample rates (including gapless queues) and switches your DAC automatically (44.1 kHz up to 384 kHz).
  - **Video / General apps active** (Infuse, Safari, Chrome, etc. while Music is idle): automatically targets **`96 kHz`** (exact 2× integer multiple of 48 kHz video audio for cleaner IIR EQ high-frequency response and soft-clip headroom), gracefully degrading to **`48 kHz`** on devices that do not support 96 kHz, and leaving single-rate devices untouched.
  - **Zero-Leak Smooth Switching**: keeps the `.muted` Process Tap alive during DAC re-clocking, overlaps AU/Surround format updates in parallel with hardware locking, and uses a signal-triggered 45 ms Raised-Cosine S-curve fade-in synced to the exact first audible sample.
- **Zero-Interruption Dolby Atmos Handling (`Atmos Mode ▸`)**:
  - **`EQ Only`** (default) — seamlessly fades out Spatial upmix (~40 ms, zero IOProc stop) when Apple Music plays Dolby Atmos / multichannel tracks while keeping your headphone EQ calibration active.
  - **`Full Passthrough`** — completely releases takeover for native Apple spatial hardware (e.g. AirPods).
  - **`Full Processing`** — keeps both Spatial and EQ active without special Atmos handling.
- **Auto Standby & Per-Device Allowlist**:
  - All output devices default to Passthrough until explicitly enabled via **Enable**.
  - **`Auto Standby`** (toggleable, default on) monitors Core Audio process activity and automatically suspends IOProc and unloads the AU after 30 seconds of silence (`0.0% CPU`, `0` idle wakeups), waking smoothly the instant any target app plays audio.
- **Minimalist Menu Bar UX**:
  - Pure icon-only 3-bar EQ menu bar indicator with color-coded status dot (Green: Active, Teal: Atmos, Orange: Bypassed, Blue: Standby, Gray: Passthrough/Waiting, Red: Error)
  - `Option + Left-Click` or `Right-Click` on the menu bar icon for instant Bypass A/B comparison
  - Keyboard shortcuts: `⌘B` Bypass, `⌘E` Open Plugin UI, `⌘R` Reconnect, `⌘Q` Quit

---

## Signal Chain

```mermaid
flowchart LR
    A["Audio Source<br/>All System Audio / Selected Apps"] --> B["Spatial Stage<br/>BS2B Front + AUSpatialMixer HRTFHQ"]
    B --> C["Audio Unit Slot<br/>None or Any aufx Plugin"]
    C --> D["Soft-Clip Safety<br/>-0.3 dBFS"]
    D --> E["Master S-Curve<br/>Fade Envelope"]
    E --> F["Physical Output<br/>DAC / Headphones"]
```

---

## Requirements

- **Apple Silicon Mac (`arm64`)**
- **macOS 15.0+** (built with Swift 6; tested on macOS 27+)
- **For building from source**: Xcode Command Line Tools (`xcode-select --install`) — full Xcode is **not** required

---

## Installation

### Option 1: Download Prebuilt App (Releases)

1. Download `AudioStage-v2.0.0-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Unzip and move `AudioStage.app` to `/Applications/`.
3. Because this open-source build is ad-hoc signed (not Apple Developer notarized), clear the macOS quarantine attribute once before opening:
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. Launch **AudioStage** from `/Applications` or Spotlight.

### Option 2: Build from Source

```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

---

## First-Run Setup

1. Connect your headphones or DAC and launch **AudioStage**.
2. Click the **AudioStage** menu bar icon and select **Enable** for your current output device (all devices default to Passthrough and are remembered once enabled).
3. On first activation, macOS will ask for **System Audio Recording Only** (Audio Capture) permission—approve it so Core Audio Process Tap can capture audio.
4. Choose your preferred **Source**, **Spatial** mode, and **Plugin** (`None` or any installed Audio Unit, press `⌘E` to open its UI).

---

## Project Structure

- `Sources/AudioStage/App/` — Single-instance entry point, lifecycle cleanup, and state coordination
- `Sources/AudioStage/Audio/` — Multi-source Process Tap, audio app catalog, Private Aggregate Device, RT-safe IOProc render engine, Surround HRTF engine, HAL activity monitor, Apple Music stream observer, and event-driven DAC sample-rate controller
- `Sources/AudioStage/AU/` — Audio Unit discovery, optional `None` mode, instantiation, parameter observation, and `fullState` persistence
- `Sources/AudioStage/UI/` — Minimalist menu bar controller and floating pinnable AU window controller
- `Sources/AudioStage/Persistence/` — Per-device allowlist and user preferences store
- `Scripts/` — One-command `.app` bundle builder and app icon generator

---

## License

Released under the [MIT License](LICENSE).
