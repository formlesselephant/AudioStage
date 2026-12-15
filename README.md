# MusicAUHost

English | [简体中文](README_CN.md)

A minimalist, zero-driver macOS menu bar Audio Unit host built specifically for **Apple Music**.

Developed by **Gemini4neon** using 100% native Apple frameworks (`CoreAudio`, `AudioToolbox`, `AVFAudio`, `CoreAudioKit`, `AppKit`, `SwiftUI`) with zero third-party dependencies.

---

## Why MusicAUHost?

Listening to Apple Music with third-party Audio Unit plugins (such as headphone calibration EQs like **AIAIAI TMA-2 EQ Machine** or Apple's built-in **AUNBandEQ**) on macOS normally requires installing virtual audio drivers (BlackHole, Loopback, etc.) or running heavy system-wide DSP daemons.

**MusicAUHost** uses macOS's native **Core Audio Process Tap** API to intercept `Music.app` directly in memory—no virtual sound cards, no background daemons, and instant hardware passthrough the moment you quit.

---

## Key Features

- **Zero Virtual Drivers & Clean Teardown**: Captures `com.apple.Music` via `AudioHardwareCreateProcessTap` and routes through a private in-memory `AudioAggregateDevice` with drift compensation. Quitting immediately restores direct Apple Music hardware output.
- **Any `aufx` Audio Unit + State Persistence**: Enumerates all installed macOS Audio Unit Effect (`aufx`) plugins, automatically prioritizes `AIAIAI: TMA-2 EQ Machine` if present, persists each plugin's `fullState`, and opens its native UI (`requestViewController`, falling back to `AUGenericViewController`) in a pinnable floating window.
- **Automatic Lossless / Hi-Res Sample Rate Switching**: Tracks Apple Music's active and gapless-queued playback sample rates and switches your DAC's nominal sample rate automatically (supporting 44.1 kHz up to 384 kHz).
- **Automatic Dolby Atmos Passthrough**: Automatically releases takeover when Dolby Atmos playback is detected so native spatial rendering remains untouched.
- **Hybrid Spatial Audio Engine**:
  - `Off`
  - `Nearfield` — BS2B (Chu Moy) crossfeed for natural speaker-like stereo imaging with flat 0.000 dB mono/bass response
  - `Surround 4.0` / `Surround 6.0` — BS2B Front paired with >160 Hz 4-stage Schroeder all-pass decorrelated Side/Rear channels rendered through Apple's `AUSpatialMixer` (`HRTFHQ`)
  - `Wide Envelopment` toggle for expanded rear ambience
- **Click-Free Smooth Transitions**: Sample-rate-adaptive Raised-Cosine S-curve crossfades and lock-free hot-attach/detach across Spatial modes, Bypass, plugin switches, Enable toggling, Atmos passthrough, and DAC sample-rate changes—plus a transparent `-0.3 dBFS` soft-clipper safety limiter.
- **Per-Device Allowlist & ~0% Idle Footprint**: All output devices default to Passthrough until explicitly enabled. When paused, in Passthrough, or waiting for Apple Music, the AU instance and UI are unloaded (`0.0% CPU`, `0` idle wakeups).
- **Minimalist Menu Bar UX**:
  - Pure icon-only 3-bar EQ menu bar indicator
  - `Option + Left-Click` or `Right-Click` on the menu bar icon for instant Bypass A/B comparison
  - Keyboard shortcuts: `⌘B` Bypass, `⌘E` Open Plugin UI, `⌘R` Reconnect, `⌘Q` Quit

---

## Signal Chain

```mermaid
flowchart LR
    A["Apple Music<br/>Process Tap"] --> B["Spatial Stage<br/>BS2B Front + AUSpatialMixer HRTFHQ"]
    B --> C["Audio Unit Effect<br/>e.g. TMA-2 EQ Machine"]
    C --> D["Soft-Clip Safety<br/>-0.3 dBFS"]
    D --> E["Master S-Curve<br/>Fade Envelope"]
    E --> F["Physical Output<br/>DAC / Headphones"]
```

---

## Requirements

- **Apple Silicon Mac (`arm64`)**
- **macOS 15.0+** (built with Swift 6; tested on macOS Tahoe / 27+)
- **For building from source**: Xcode Command Line Tools (`xcode-select --install`) — full Xcode is **not** required

---

## Installation

### Option 1: Download Prebuilt App (Releases)

1. Download `MusicAUHost-v1.0.0-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/MusicAUHost/releases).
2. Unzip and move `MusicAUHost.app` to `/Applications/`.
3. Because this open-source build is ad-hoc signed (not Apple Developer notarized), clear the macOS quarantine attribute once before opening:
   ```bash
   xattr -dr com.apple.quarantine /Applications/MusicAUHost.app
   ```
4. Launch **MusicAUHost** from `/Applications` or Spotlight.

### Option 2: Build from Source

```bash
git clone https://github.com/formlesselephant/MusicAUHost.git
cd MusicAUHost
./Scripts/build-app.sh
cp -R build/MusicAUHost.app /Applications/
open /Applications/MusicAUHost.app
```

---

## First-Run Setup

1. Start **Apple Music** and connect your headphones or DAC.
2. Click the **MusicAUHost** menu bar icon and select **Enable** for your current output device (all devices start in Passthrough by default and are remembered once enabled).
3. On first activation, macOS will ask for **System Audio Recording Only** (Audio Capture) permission—approve it so Core Audio Process Tap can capture `Music.app`.
4. Open **Plugin** to pick your Audio Unit, or press `⌘E` to adjust its UI.

---

## Project Structure

- `Sources/MusicAUHost/App/` — Single-instance entry point, lifecycle cleanup, and state coordination
- `Sources/MusicAUHost/Audio/` — Process Tap, Private Aggregate Device, RT-safe IOProc render engine, Surround HRTF engine, HAL monitor, Apple Music stream observer, and DAC sample-rate controller
- `Sources/MusicAUHost/AU/` — Audio Unit discovery, instantiation, parameter observation, and `fullState` persistence
- `Sources/MusicAUHost/UI/` — Minimalist menu bar controller and floating pinnable AU window controller
- `Sources/MusicAUHost/Persistence/` — Per-device allowlist and user preferences store
- `Scripts/` — One-command `.app` bundle builder and app icon generator

---

## License

Released under the [MIT License](LICENSE).
