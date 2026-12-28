# AudioStage

English | [简体中文](README_CN.md) | [Complete User Guide](docs/guides/COMPLETE_USER_GUIDE.md) | [Docs Hub](docs/README.md)

A minimalist native macOS menu bar spatial audio engine, MIMO BRIR room convolver, and Audio Unit host for **all system audio**, **Apple Music**, and **Dolby Atmos 7.1.4** on Apple Silicon.

Built with 100% native Apple frameworks (`CoreAudio`, `AudioToolbox`, `AVFAudio`, `Accelerate`, `CoreAudioKit`, `AppKit`, `ServiceManagement`) and zero third-party package dependencies.

<p align="center">
  <img src="docs/assets/audiostage-demo.gif" alt="AudioStage Live 7.1.4 Signal Monitor & Bypass Demo" width="680" />
</p>

## Key Features (`v3.8.0`)

- **Dual-Mode Audio Routing (`Source ▸`)**:
  - **Stereo Capture** (`All System Audio` / `Selected Apps`) — zero virtual drivers via native Core Audio Process Tap, with optional `Exclude Calls` for conferencing apps.
  - **Discrete Multichannel (`Atmos 7.1.4`)** — true 12-channel (`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`) discrete capture via a 16-channel Core Audio Process Tap on `BlackHole 16ch` (**zero microphone input permission, zero orange mic indicator**). Automatically detects Stereo vs. Multichannel tracks in real time (`0 ms` attack, `1.5 s` AutoMix tail hold, `40 ms` S-curve crossfade) so mixed Apple Music playlists switch seamlessly between Stereo and Atmos.
- **Native Zero-Latency MIMO BRIR Convolver (`Stage ▸`)**:
  - Powered by Apple Accelerate `vDSP_DFT_zrop` uniform partitioned overlap-save (UPOLS) convolution.
  - Supports `4ch` (2.0), `7ch` / `14ch` (HeSuVi 7.1), and `22ch` (Atmos 7.1.4) `.wav`, `.aiff`, and `.caf` BRIR files with high-precision `AVAudioConverter` resampling, automatic Front-to-LFE direct-peak time alignment, and `-3.5 dB` transient headroom in `BRIR Auto Level`.
  - **Load-Time Center `0°` Symmetrization & `5:3` `Center Focus`**: automatically removes residual `C→L/C→R` direct-sound ITD/ILD asymmetry and aligns polarity/phase to `FL+FR` at load time (zero RT CPU cost, preserving `> 15 ms` late-reverb decorrelation), paired with the upgraded `5:3` (`0.780 / 0.468`) `Center Focus` matrix for rock-solid centered vocals (`-0.03 dB` mean loudness delta) and wide stereo imaging.
  - **3-Section `Engine` Menu**: cleanly separated into **`Built-in`**, **`BRIR Presets`** (9 objectively verified production rooms ordered from dry to spacious), and **`BRIR Personal`** (`BRIRs/Personal/` for your own personalized HRTF/BRIR imports).
  - Independent **Stereo** and **Atmos 7.1.4** `Engine` and 5-tier time-scale `Room Tail` controls (`Min · 32 ms`, `Short · 100 ms`, `Medium · 220 ms`, `Long · 450 ms`, `Full · 1.0 s`).
- **Transparent Lookahead Limiter & `Auto Clip Guard`**:
  - **`2.0 ms` Lookahead, Stereo-Linked, Zero-Overshoot Peak Limiter** (`-1.0 dBFS` ISP-safe ceiling, `-0.1 dBFS` final backstop, `50–180 ms` adaptive release, bit-perfect pass-through below ceiling).
  - **`Auto Clip Guard`** (default on under `Output Gain ▸`): when `Output Gain > 0.0 dB` and sustained dynamics drive limiter GR past `1.5 dB`, gently trims gain by `0.5–2.0 dB` (`600 ms` cooldown) down to a `0.0 dB` floor.
- **Click-Free Zero-Stop Transitions & Ear-Safe Design**:
  - `45 ms` lock-free true crossfade when switching BRIR rooms, `Room Tail`, or `BRIR Auto Level`; zero-stop mute-swap for `Built-in` / AU changes; `35 ms` S-curve fade-out + `30 ms` DMA drain on teardown.
  - Zero-double-attenuation keyboard volume mirroring in `Atmos 7.1.4` and **`42%` safe initial volume** on newly seen output devices.
- **Decoupled Audio Unit Slot (`Plugin ▸`)**:
  - Run `None` (zero overhead) or any installed macOS `aufx` Audio Unit (recommended: **ZL Audio: ZL Equalizer 2** for minimum-phase B&K 5128 headphone calibration) with per-device `fullState` persistence, crash-invalidation auto-bypass, and a pinnable floating UI (`⌘E`).
- **Gain Staging, Per-Device Profiles & Live `Signal Monitor` (`Settings ▸`)**:
  - **Pre-EQ `Atmos Gain`** (`-6 dB` to `+4 dB`, default `0 dB`) and **Post-EQ `Output Gain`** (`-6.0 dB` to `+6.0 dB`, `0.0 dB` bit-perfect bypass) with hardened **`Match Dry Level`** (`3.5 s` window, `-3.5 dBFS` peak safety ceiling).
  - **Live `Signal Monitor` (`⌘M`)**: resizable floating panel (`348×216` to `820×460`, `0.0%` idle overhead when closed) showing active DSP chain, sample rate & total latency (including `2.0 ms` limiter lookahead), 30 Hz VU-smoothed spatial stage (**Atmos 7.1.4** + dynamic **Stereo** virtual speakers), stereo peak meter with `1.5 s` peak hold, `Gain Delta`, `DSP Load`, and 3-state **`Clean` / `Limit · -X.X dB` / `Clip · N`** badge.
  - **Per-Device Profiles & `Launch at Login`**: remembers AU plugin state, Stereo/Atmos Stage settings, `Atmos Gain`, and `Output Gain` independently per output device, plus native `SMAppService` login-item support, `Auto Sample Rate`, and `Auto Standby` (`0.0% CPU` after 30 s of silence).

## Signal Chain

```mermaid
flowchart LR
    S1["Stereo Capture or Atmos 7.1.4"] --> R["Auto Stereo and Multichannel Router"]
    R --> E1["Stereo Stage: Layout + 5:3 Center Focus + Engine + Room Tail"]
    R --> E2["Atmos 7.1.4 Stage: Engine + Room Tail + Atmos Gain"]
    E1 --> AU["Audio Unit Slot: None or aufx Plugin"]
    E2 --> AU
    AU --> OG["Output Gain: 0 dB Bypass / Trim / Auto Clip Guard"]
    OG --> LIM["2.0 ms Lookahead Transparent Limiter (-1.0 dBFS ISP)"]
    LIM --> OUT["Physical DAC / Headphones"]
```

## Requirements

- **Apple Silicon Mac (`arm64`)**
- **macOS 15.0+** (built with Swift 6)
- **Optional**: [BlackHole 16ch](https://existential.audio/blackhole/) (for `Atmos 7.1.4`) and **ZL Equalizer 2** (AU-only, for Layer 2 headphone calibration)
- **Optional for building from source**: Xcode Command Line Tools (`xcode-select --install`)

## Quick Start

For the full **3-layer walkthrough** (Layer 1: Rendering Architecture & Principles, Layer 2: Basic Setup, Layer 3: Advanced Operations & Complete Options Reference), see the **[Complete User Guide](docs/guides/COMPLETE_USER_GUIDE.md)**.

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

In **Apple Music**, open `Music ▸ Settings ▸ Playback` and set **Dolby Atmos** to **Automatic**. With **Always On**, Music can mix Atmos down to two channels for headphones before AudioStage receives it. AudioStage automatically configures `BlackHole 16ch` to 16-channel `Atmos 7.1.4`—no Audio MIDI Setup needed.

### 3. Install the 9 Production BRIR Presets (Optional)

The companion BRIR presets pack (`AudioStage-BRIR-Presets-v3.7.0.zip`, fully compatible with `v3.8.0` load-time Center `0°` calibration) includes 9 objectively verified production rooms ordered from dry to spacious:

| # | Preset File | Format / Length | Recommended Use |
| :---: | :--- | :---: | :--- |
| 1 | `Reference - Dry.wav` | `22ch / 32 ms` | Ultra-clean reference externalization with zero room tail |
| 2 | `Studio - Calypso.wav` | `14ch / 500 ms` | Tight, musical studio room for everyday Stereo listening |
| 3 | `Studio - BBC.wav` | `22ch / 336 ms` | True-3D reference control room for Atmos music & vocals |
| 4 | `Studio - WDR.wav` | `14ch / 500 ms` | Airier broadcast control room for jazz, chamber, & rock |
| 5 | `Studio - Salford.wav` | `14ch / 500 ms` | Widest, most open Studio room for natural spaciousness |
| 6 | `Cinema - ASH Focus.wav` | `22ch / 500 ms` | Focused 7.1.4 cinema room for Atmos music & clear dialogue |
| 7 | `Cinema - ASH Hall.wav` | `22ch / 500 ms` | Enveloping 7.1.4 theater room for immersive movies |
| 8 | `Cinema - ASH Wide.wav` | `22ch / 500 ms` | Wide-screen 7.1.4 soundstage for large-scale cinema |
| 9 | `Hall - WDR.wav` | `14ch / 800 ms` | Authentic 800 ms concert hall for orchestral & classical |

1. Click the **AudioStage** menu bar icon → `Stage ▸ Open BRIR Folder` (`~/Library/Application Support/AudioStage/BRIRs/`).
2. Copy the 9 `.wav` files into that folder (personal HRTF/BRIR files go in `BRIRs/Personal/` or via `Import BRIR…`).

### 4. Everyday Controls

- **`Option + Left-Click`** or **Right-Click** on the menu bar icon: instant **Bypass** A/B toggle.
- Shortcuts: `⌘B` Bypass, `⌘E` Open Plugin UI, `⌘M` Signal Monitor, `⌘R` Reconnect, `⌘Q` Quit.
- Status dot colors: **Green** (Stereo Active), **Teal** (Atmos Active), **Orange** (Bypassed), **Blue** (Standby), **Gray** (Passthrough / Waiting), **Red** (Error / Permission Required).

## Documentation

- **[Complete User Guide (EN)](docs/guides/COMPLETE_USER_GUIDE.md)** | **[全流程使用与调校教程 (中文)](docs/guides/COMPLETE_USER_GUIDE_CN.md)**
- **[Documentation Hub (`docs/`)](docs/README.md)** — Headphone EQ AI prompt guide, `HeadphoneABMatcher` guide, acoustic calibration & BRIR standards, blind test reports, and engineering playbook.

## License

Released under the [MIT License](LICENSE).
