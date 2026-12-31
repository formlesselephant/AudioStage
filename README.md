# AudioStage

English | [简体中文](README_CN.md) | [Complete User Guide](docs/guides/COMPLETE_USER_GUIDE.md) | [Docs Hub](docs/README.md)

A minimalist native macOS menu bar spatial audio engine, MIMO BRIR room convolver, and Audio Unit host for **all system audio**, **Apple Music**, and **Dolby Atmos 7.1.4** on Apple Silicon.

Built with 100% native Apple frameworks (`CoreAudio`, `AudioToolbox`, `AVFAudio`, `Accelerate`, `CoreAudioKit`, `AppKit`, `ServiceManagement`) with no third-party packages to install. The stereo upmix is based on the open-source [UpmixRT](https://github.com/sweetspotsoundsystem/upmix-rt), whose code is included.

## Features (`v3.12.1`)

- **Source**: all system audio or selected apps with no virtual driver, or `Atmos 7.1.4` through BlackHole 16ch.
- **Headphones**: save the plugin, its settings and the room setup as a preset; switch, import and export presets.
- **Stage**: pick a room (built-in, three virtual rooms, the BRIR room pack or your own), with tail length, layout and `Center Focus`. In Ideal rooms, optional `Moving Speakers` places sounds between speakers for multichannel Atmos and Surround 7.1.4 upmixing.
- **Surround 7.1.4 for stereo**: spreads any stereo music over 11 virtual speakers, overhead included, in a `Focused` or a `Spacious` sound.
- **Plugin**: one Audio Unit slot for headphone EQ or other effects.
- **Gain**: `Output Gain` with loudness `Match`, a separate `Atmos Gain`, and a peak limiter.
- **Signal Monitor**: a live view of the sound field, level and load.
- **AirPlay**: works with stereo sources, not with `Atmos 7.1.4`.
- **Safety**: a new output stays untouched until you enable it, and a disconnected DAC mutes the Mac instead of jumping to the speakers.

## Signal Chain

```mermaid
flowchart LR
    ST["Stereo capture"] -->|"Nearfield"| RM["Room"]
    ST -->|"Surround 7.1.4"| UP["Upmix to 11 speakers"]
    UP --> RM
    ST -->|"Off"| AU["Audio Unit plugin"]
    AT["Atmos 7.1.4 through BlackHole"] --> RM
    RM --> AU
    AU --> OG["Output Gain"]
    OG --> LIM["Peak limiter"]
    LIM --> OUT["DAC or headphones"]
```

The room creates the space, and the plugin corrects the headphones. `Surround 7.1.4` separates the direct sound from the ambience and places both around you before the room.

## Requirements

- **Apple Silicon Mac (`arm64`)**
- **macOS 27.0 or later** (on macOS 15 to 26, use the older `v3.8.0`)
- **Optional**: [BlackHole 16ch](https://existential.audio/blackhole/) for `Atmos 7.1.4`, and an Audio Unit EQ such as **ZL Equalizer 2**
- **To build from source**: Xcode Command Line Tools (`xcode-select --install`)

## Quick Start

Full instructions are in the **[Complete User Guide](docs/guides/COMPLETE_USER_GUIDE.md)**.

### 1. Install AudioStage

#### Option A: Download Prebuilt App (Recommended)
1. Download `AudioStage-v3.12.1-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Unzip and move `AudioStage.app` into `/Applications/`.
3. Remove the macOS quarantine flag once (ad-hoc signed open-source build):
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. Launch **AudioStage** from `/Applications` or Spotlight.

> **Mainland China Mirror (Offline Bundle)**: If GitHub is slow or unreachable, download `AudioStage-v3.12.1-Offline-arm64.zip` (includes `AudioStage.app`, 12 rooms, the `ZL Equalizer 2` AU, offline docs and a one-click installer) from **[Lanzou Cloud](https://wwbwb.lanzouc.com/b01jtn2uwd)** (password: **`hp5c`**). `BlackHole 16ch` is not in the bundle: for `Atmos 7.1.4`, install it from [the official site](https://existential.audio/blackhole/) (the installer shows the page and can open it).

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

Download `AudioStage-BRIR-Presets-v3.12.0.zip` from the [v3.12.0 release](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0) (the rooms have not changed since). Open `Settings` → `Open Rooms Folder` and copy the files there, keeping the `Virtual` subfolder as it is. Use `Import Room…` for your own. The [user guide](docs/guides/COMPLETE_USER_GUIDE.md) lists the twelve pack rooms. If you have the v3.11 pack, replace the `Virtual` rooms: they are new versions.

### 4. First Run and Everyday Controls

1. Click the menu bar icon, then **Enable on This Device**, and allow audio capture.
2. Pick a **Source**, a **Plugin** and a **Stage** room, then **Save as New Preset…** under **Headphones**.

- **Right-click** or **Option-click** the menu bar icon to switch **Bypass**.
- With the panel open: `⌘B` Bypass, `⌘E` plugin window, `⌘M` Signal Monitor, `⌘R` Reconnect, `⌘,` Settings, `⌘Q` Quit.

## Documentation

- **[Complete User Guide (EN)](docs/guides/COMPLETE_USER_GUIDE.md)** | **[全流程使用与调校教程 (中文)](docs/guides/COMPLETE_USER_GUIDE_CN.md)**
- **[Documentation Hub (`docs/`)](docs/README.md)** — Headphone EQ AI prompt guide, `HeadphoneABMatcher` guide, acoustic calibration & BRIR standards, blind test reports, and engineering playbook.

## License

The app code is under the [MIT License](LICENSE). It includes code from UpmixRT, also MIT ([license](Resources/licenses/UpmixRT.txt)). Each room file has its own license, listed in `ROOM_LICENSES.txt` in the pack (`Resources/licenses/ROOM_LICENSES.txt` in this repository). Seven of the rooms come from ASH-Listening-Set and are for non-commercial use only.
