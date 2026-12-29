# AudioStage

English | [简体中文](README_CN.md) | [Complete User Guide](docs/guides/COMPLETE_USER_GUIDE.md) | [Docs Hub](docs/README.md)

A minimalist native macOS menu bar spatial audio engine, MIMO BRIR room convolver, and Audio Unit host for **all system audio**, **Apple Music**, and **Dolby Atmos 7.1.4** on Apple Silicon.

Built with 100% native Apple frameworks (`CoreAudio`, `AudioToolbox`, `AVFAudio`, `Accelerate`, `CoreAudioKit`, `AppKit`, `ServiceManagement`) and zero third-party package dependencies.

<p align="center">
  <img src="docs/assets/audiostage-demo.gif" alt="AudioStage Live 7.1.4 Signal Monitor & Bypass Demo" width="680" />
</p>

## Features (`v3.11.0`, in development)

- **Source**: all system audio or selected apps with no virtual driver, or `Atmos 7.1.4` through BlackHole 16ch.
- **Headphones**: save the plugin, its settings and the room setup as a preset; switch, import and export presets.
- **Stage**: pick a room (built-in, the BRIR room pack or your own), with tail length, layout and `Center Focus`.
- **Plugin**: one Audio Unit slot for headphone EQ or other effects.
- **Gain**: `Output Gain` with loudness `Match`, a separate `Atmos Gain`, and a peak limiter.
- **Signal Monitor**: a live view of the sound field, level and load.
- **Safety**: a new output stays untouched until you enable it, and a disconnected DAC mutes the Mac instead of jumping to the speakers.

## Signal Chain

```mermaid
flowchart LR
    S["Stereo capture or Atmos 7.1.4"] --> R["Stage room"]
    R --> AU["Audio Unit plugin"]
    AU --> OG["Output Gain"]
    OG --> LIM["Peak limiter"]
    LIM --> OUT["DAC or headphones"]
```

## Requirements

- **Apple Silicon Mac (`arm64`)**
- **macOS 27.0 or later** (the public `v3.8.0` release runs on macOS 15.0+)
- **Optional**: [BlackHole 16ch](https://existential.audio/blackhole/) for `Atmos 7.1.4`, and an Audio Unit EQ such as **ZL Equalizer 2**
- **To build from source**: Xcode Command Line Tools (`xcode-select --install`)

## Quick Start

The latest public release is `v3.8.0`; this text describes `v3.11.0`, which is still in development and has no download yet (build it from source).

Full instructions are in the **[Complete User Guide](docs/guides/COMPLETE_USER_GUIDE.md)**.

### 1. Install AudioStage

#### Option A: Download Prebuilt App (Recommended)
1. Download `AudioStage-v3.8.0-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Unzip and move `AudioStage.app` into `/Applications/`.
3. Remove the macOS quarantine flag once (ad-hoc signed open-source build):
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. Launch **AudioStage** from `/Applications` or Spotlight.

> **Mainland China Mirror (Offline All-in-One Bundle, ~16 MB)**: If GitHub is slow or unreachable, download `AudioStage-v3.8.0-Offline-arm64.zip` (includes `AudioStage.app`, all 9 BRIR presets, offline `BlackHole 16ch` + `ZL Equalizer 2` AU dependencies, full offline docs, and one-click installer) from **[Lanzou Cloud](https://wwbwb.lanzouc.com/b01jtn2uwd)** (password: **`hp5c`**).

#### Option B: Build from Source
```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

### 2. Install Optional Dependencies (`BlackHole 16ch` + `ZL Equalizer 2`)

If you only use **Stereo Capture** without post-EQ, skip this step completely. Otherwise run the one-step installer (and **reboot your Mac** after installing `BlackHole 16ch`):

```bash
./Scripts/install-deps.sh
```

Then choose `Source` → `Atmos 7.1.4`. In **Apple Music**, open `Music ▸ Settings ▸ Playback` and set **Dolby Atmos** to **Automatic**. With **Always On**, Music can mix Atmos down to two channels before AudioStage receives it.

### 3. Add Rooms (Optional)

Open `Settings` → `Open Rooms Folder` and copy the BRIR room files there, or use `Import Room…` for your own. The [user guide](docs/guides/COMPLETE_USER_GUIDE.md) lists the nine pack rooms.

### 4. First Run and Everyday Controls

1. Click the menu bar icon, then **Enable on This Device**, and allow audio capture.
2. Pick a **Source**, a **Plugin** and a **Stage** room, then **Save as New Preset…** under **Headphones**.

- **Right-click** or **Option-click** the menu bar icon to switch **Bypass**.
- With the panel open: `⌘B` Bypass, `⌘E` plugin window, `⌘M` Signal Monitor, `⌘R` Reconnect, `⌘,` Settings, `⌘Q` Quit.

## Documentation

- **[Complete User Guide (EN)](docs/guides/COMPLETE_USER_GUIDE.md)** | **[全流程使用与调校教程 (中文)](docs/guides/COMPLETE_USER_GUIDE_CN.md)**
- **[Documentation Hub (`docs/`)](docs/README.md)** — Headphone EQ AI prompt guide, `HeadphoneABMatcher` guide, acoustic calibration & BRIR standards, blind test reports, and engineering playbook.

## License

Released under the [MIT License](LICENSE).
