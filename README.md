# AudioStage

English | [简体中文](README_CN.md)

A minimalist native macOS menu bar spatial audio engine, MIMO BRIR room convolver, and Audio Unit host for **all system audio**, **Apple Music**, and **Dolby Atmos 7.1.4** on Apple Silicon.

Built with 100% native Apple frameworks (`CoreAudio`, `AudioToolbox`, `AVFAudio`, `Accelerate`, `CoreAudioKit`, `AppKit`, `SwiftUI`) and zero third-party package dependencies.

---

## Key Features

- **Dual-Mode Audio Routing (`Source ▸`)**:
  - **Stereo Capture** (`All System Audio` / `Selected Apps`) — zero virtual drivers via native Core Audio Process Tap, with optional `Exclude Calls` for conferencing apps.
  - **Discrete Multichannel (`Atmos 7.1.4`)** — true 12-channel (`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`) discrete capture via `BlackHole 16ch`. Automatically detects Stereo vs. Multichannel tracks in real time (`0 ms` attack, `1.5 s` AutoMix tail hold, `40 ms` S-curve crossfade) so mixed Apple Music playlists switch seamlessly between Stereo and Atmos.
- **Native Zero-Latency MIMO BRIR Convolver (`Stage ▸`)**:
  - Powered by Apple Accelerate `vDSP_DFT_zrop` uniform partitioned overlap-save (UPOLS) convolution.
  - Supports `4ch` (2.0), `7ch` / `14ch` (HeSuVi 7.1), and `22ch` (Atmos 7.1.4) `.wav`, `.aiff`, and `.caf` BRIR files with high-precision `AVAudioConverter` resampling and automatic Front-to-LFE direct-peak time alignment.
  - **`Center Focus`** (default on for 14ch/22ch Stereo BRIRs): coherently anchors `> 200 Hz` center vocals to the BRIR's real `0°` center speaker while keeping `< 200 Hz` bass 100% locked in `FL / FR`, eliminating the `1–2.5 kHz` phantom-center comb-filter dip with loudness matching (`±0.3 dB`).
  - Independent **Stereo** and **Atmos 7.1.4** `Engine` and 5-tier `Room Tail` controls (`Dry · 32 ms`, `Tight · 80 ms`, `Control · 140 ms`, `Studio · 220 ms`, `Full · 300 ms`).
  - Built-in zero-dependency engines included: **BS2B + Apple `AUSpatialMixer` (`HRTFHQ`)** for Stereo (`Nearfield`, `Surround 4.0`, `Surround 6.0`, `Wide Envelopment`) and **12-channel Hybrid HRTF** for Atmos 7.1.4.
- **Click-Free Zero-Stop Transitions**:
  - `45 ms` lock-free true crossfade when switching BRIR rooms, `Room Tail`, or `BRIR Auto Level` (zero silence gap, zero `AudioDeviceStop`).
  - Zero-stop mute-swap when switching between `Built-in` and Custom BRIR or swapping Audio Units.
  - `35 ms` S-curve fade-out + `30 ms` pure-zero hardware DMA drain before tearing down aggregate devices.
- **Zero-Double-Attenuation Volume Mirroring & Ear-Safe Design**:
  - In `Atmos 7.1.4` mode, macOS keyboard volume/mute keys mirror live onto your physical DAC while `RealtimeRenderEngine` applies exact 32-bit float inverse compensation—never raising physical headphone volume to 100%.
- **Decoupled Audio Unit Slot (`Plugin ▸`)**:
  - Run `None` (0 plugin overhead) or any installed macOS `aufx` Audio Unit (e.g. **AIAIAI: TMA-2 EQ Machine**, **Apple: AUNBandEQ**) with `fullState` persistence and a pinnable floating UI (`⌘E`).
- **Smart Sample Rate, Loudness & Standby (`Settings ▸`)**:
  - `Auto Sample Rate` (bit-accurate Apple Music lossless rate tracking + `96 → 48 kHz` ladder for general media).
  - `BRIR Auto Level` (global `150 Hz–6 kHz` pink-noise broadband normalization preserving exact ILD/ITD and frequency response).
  - `Atmos Gain` (`-3 dB` to `+8 dB`, default `+2 dB`) for balancing Dolby Atmos loudness against Stereo tracks.
  - `Auto Standby` (`0.0% CPU` after 30 s of silence) + per-device `Enable` allowlist + automatic hot-plug & Control Center device-switching recovery.

---

## Signal Chain

```mermaid
flowchart LR
    S1["Stereo Capture or Atmos 7.1.4"] --> R["Auto Stereo and Multichannel Router"]
    R --> E1["Stereo Stage: Layout + Engine + Room Tail"]
    R --> E2["Atmos 7.1.4 Stage: Engine + Room Tail + Atmos Gain"]
    E1 --> AU["Audio Unit Slot: None or aufx Plugin"]
    E2 --> AU
    AU --> SC["Soft-Clip Safety -0.3 dBFS and S-Curve Envelope"]
    SC --> OUT["Physical DAC / Headphones"]
```

---

## Requirements

- **Apple Silicon Mac (`arm64`)**
- **macOS 15.0+** (built with Swift 6)
- **Optional for `Atmos 7.1.4`**: [BlackHole 16ch](https://existential.audio/blackhole/)
- **Optional for building from source**: Xcode Command Line Tools (`xcode-select --install`)

---

## Installation & Setup Guide

### 1. Install AudioStage

#### Option A: Download Prebuilt App (Recommended)
1. Download `AudioStage-v3.4.1-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Unzip and move `AudioStage.app` into `/Applications/`.
3. Because this open-source build is ad-hoc signed, remove the macOS quarantine flag once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. Launch **AudioStage** from `/Applications` or Spotlight.

#### Option B: Build from Source
```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

---

### 2. Install `BlackHole 16ch` (Required Only for `Atmos 7.1.4`)

If you only use **Stereo Capture** (`All System Audio` / `Selected Apps`), you can skip this step completely.

To unlock native 12-channel discrete **Dolby Atmos 7.1.4** decoding from Apple Music, Infuse, or IINA:

1. Install `BlackHole 16ch` via Homebrew (or download the official installer from [existential.audio/blackhole](https://existential.audio/blackhole/)):
   ```bash
   brew install blackhole-16ch
   ```
2. **Reboot your Mac** (required by macOS Core Audio HAL for the virtual driver to load).
3. **No Audio MIDI Setup needed**: AudioStage automatically configures `BlackHole 16ch` to Apple's 16-channel `Atmos 7.1.4` speaker layout and synchronizes sample rates whenever you activate `Source ▸ Atmos 7.1.4`.
4. In **Apple Music**: open `Music ▸ Settings ▸ Playback` and set **Dolby Atmos** to **Always On** (or **Automatic**).

---

### 3. Install Curated BRIR Presets (Optional)

Release `v3.4.1` includes a ready-to-use pack of 5 tuned BRIR rooms (`AudioStage-BRIR-Presets-v3.4.1.zip`):

| Preset File | Channels | Duration | Recommended Use |
|---|---|---|---|
| `Music - Dry Reference.wav` | 22ch (7.1.4) | 32 ms | Ultra-clean reference externalization with zero room tail |
| `Music - Calypso Studio.wav` | 14ch (7.1) | 300 ms | Musical studio room for Stereo (`Control · 140 ms` recommended) |
| `Music - WDR Control Room.wav` | 14ch (7.1) | 300 ms | Tight broadcast control room for Stereo (`Tight` / `Control`) |
| `Atmos - ASH Cinema Room.wav` | 22ch (7.1.4) | 300 ms | Cinema room with full height channels for Atmos 7.1.4 (`Full · 300 ms`) |
| `Atmos - BBC Reference Studio.wav` | 22ch (7.1.4) | 300 ms | Reference studio room with full height channels for Atmos 7.1.4 (`Studio` / `Full`) |

**How to install:**
1. Download and unzip `AudioStage-BRIR-Presets-v3.4.1.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Click the **AudioStage** menu bar icon → `Stage ▸ Open BRIR Folder` (opens `~/Library/Application Support/AudioStage/BRIRs/`).
3. Copy the `.wav` files into that folder—they appear immediately under `Stage ▸ Engine`.

---

### 4. First-Run Permissions & Everyday Usage

1. Plug in your headphones or DAC and launch **AudioStage**.
2. Click the **AudioStage** menu bar icon and check **`Enable`** (every output device defaults to Passthrough until explicitly enabled).
3. **Audio Capture Permission**: On first activation in Stereo Capture mode, approve macOS **System Audio Recording Only**.
4. **Microphone Permission (for `Atmos 7.1.4`)**: When you select `Source ▸ Atmos 7.1.4`, macOS will prompt for Microphone access. Approve it so AudioStage can read the 12-channel stream from `BlackHole 16ch` (AudioStage never records or transmits real microphone audio).
5. **Quick Controls**:
   - `Option + Left-Click` or `Right-Click` on the menu bar icon: instant **Bypass** A/B toggle.
   - Shortcuts: `⌘B` Bypass, `⌘E` Open Plugin UI, `⌘R` Reconnect, `⌘Q` Quit.
   - Status dot colors: **Green** (Stereo Active), **Teal** (Atmos Active), **Orange** (Bypassed), **Blue** (Standby), **Gray** (Passthrough / Waiting), **Red** (Error / Permission Required).

---

## License

Released under the [MIT License](LICENSE).
