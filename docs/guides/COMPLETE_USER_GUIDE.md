# AudioStage v3.7.0 Complete User Guide

English | [简体中文](COMPLETE_USER_GUIDE_CN.md)

This guide walks you through **AudioStage v3.7.0** from initial installation to daily listening on Apple Silicon Macs: Stereo and native 12-channel Dolby Atmos 7.1.4 routing, choosing among the 9 production BRIR presets, Layer 2 headphone calibration with `ZL Equalizer 2`, and reading the live `Signal Monitor`.

## 1. Architecture & Signal Chain

AudioStage uses a **two-layer decoupled acoustic model (Route B)** so spatial rendering and headphone tonal calibration stay strictly independent.

```mermaid
flowchart LR
    A["Source: Stereo or Atmos 7.1.4"] --> B["Layer 1: Spatial Engine (Built-in / 9 BRIR Presets / Personal)"]
    B --> C["Loudness & Decay (AutoLevel -3.5 dB / Room Tail / Atmos Gain)"]
    C --> D["Layer 2: Headphone Calibration AU Slot (ZL Equalizer 2)"]
    D --> E["Post-EQ Output Gain & -0.3 dBFS Soft-Clip Safety"]
    E --> F["Physical DAC / Headphones"]
```

- **Layer 1 (Spatial Rendering)**: Handles binaural localization cues (ITD, ILD, pinna cues) and room reflections only—zero headphone-specific EQ coloration baked in.
- **Layer 2 (Headphone Calibration)**: Loads a minimum-phase headphone EQ in the post-convolver Audio Unit slot (recommended target: `B&K 5128 DF + -0.8 dB/oct Tilt`), delivering consistent out-of-head externalization and timbre across different headphones.
- **Independent Stereo & Atmos Profiles**: Stereo and Atmos 7.1.4 maintain separate `Engine` and `Room Tail` selections, and AudioStage stores a complete profile independently for every enabled output device.

## 2. Installation & Setup

### 2.1 Install AudioStage
1. Download `AudioStage-v3.7.0-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases), unzip it, and move `AudioStage.app` to `/Applications/`.
2. Remove the macOS quarantine attribute once (open-source ad-hoc signed build):
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
3. Launch **AudioStage** from `/Applications/` or Spotlight.

### 2.2 Install Optional Dependencies in One Step
To unlock **native 12-channel Dolby Atmos 7.1.4** (`BlackHole 16ch`) and **Layer 2 headphone EQ** (`ZL Equalizer 2` AU-only component), run the bundled installer script:

```bash
./Scripts/install-deps.sh
```

**Reboot your Mac after installing `BlackHole 16ch`** so macOS Core Audio HAL loads the virtual audio driver.

> If you only use Stereo Capture without a post-EQ plugin, skip this step—AudioStage runs with zero external dependencies.

### 2.3 First-Run Permission & Ear-Safe Initial Volume
1. Connect your headphones or DAC, click the AudioStage menu bar icon, and check **`Enable`**.
2. Approve macOS **System Audio Recording Only** when prompted. Both Stereo Capture and `Atmos 7.1.4` use Core Audio Process Tap—**no microphone permission is requested and no orange mic indicator appears**.
3. **Ear-Safe First-Device Volume**: The very first time AudioStage manages a previously unseen output device, it safely initializes output volume to **`42%`** so a default 100% slider never blasts your ears. Returning devices always keep your preferred volume.

## 3. Audio Routing: Stereo vs. Dolby Atmos 7.1.4

Open `Source ▸` in the menu bar:

- **Stereo Capture**:
  - `All System Audio`: Captures all macOS system stereo output.
  - `Selected Apps`: Restricts capture to chosen apps (e.g., Apple Music, Spotify, Chrome).
  - `Exclude Calls`: Automatically bypasses conferencing apps (Zoom, FaceTime, Teams, etc.).
- **Discrete Multichannel (`Atmos 7.1.4`)**:
  1. Select `Source ▸ Atmos 7.1.4`. AudioStage automatically configures `BlackHole 16ch` to Apple's 16-channel `7.1.4` speaker layout and synchronizes sample rates—**no manual Audio MIDI Setup required**.
  2. In **Apple Music**, open `Music ▸ Settings ▸ Playback` and set **Dolby Atmos** to **Always On** (or **Automatic**). In **Infuse** or **IINA**, leave system default output active (`BlackHole 16ch`).
  3. **Seamless Mixed-Playlist Switching**: Playing Stereo tracks while `Atmos 7.1.4` is active automatically routes them through your Stereo stage (`0 ms` attack, `1.5 s` tail hold, `40 ms` S-curve crossfade) and switches back cleanly when an Atmos track starts.
  4. **Native Keyboard Volume Mirroring**: Use your Mac's volume and mute keys normally; AudioStage captures full-scale 0 dBFS audio before driver attenuation and mirrors your volume changes live onto the physical DAC.

## 4. Choosing Among the 9 Production BRIR Presets

### 4.1 Install the BRIR Pack
1. Download and unzip `AudioStage-BRIR-Presets-v3.7.0.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Click `Stage ▸ Open BRIR Folder` (`~/Library/Application Support/AudioStage/BRIRs/`) and drop the 9 `.wav` files inside.
3. Reopen `Stage ▸ Engine` to see three organized sections:
   - **`Built-in`**: Zero-dependency engines (BS2B + Apple `AUSpatialMixer` for Stereo; 12-channel Hybrid HRTF for Atmos).
   - **`BRIR Presets`**: All 9 objectively verified, blind-tested production rooms.
   - **`BRIR Personal`**: Scans `BRIRs/Personal/` for your own personalized HRTF/BRIR files (`Import BRIR…` copies files directly here).

### 4.2 Quick Reference for All 9 Presets (Ordered Dry → Spacious)

| # | Preset | Format / Length | Physical Room Source | Character & Recommended Use |
| :---: | :--- | :---: | :--- | :--- |
| 1 | `Reference - Dry · 7.1.4` | `22ch / 32 ms` | SADIE-II `D1_KU100` anechoic | Ultra-clean zero-reverb externalization; transient reference & dense mixes |
| 2 | `Studio - Calypso · 7.1` | `14ch / 500 ms` | TU Berlin Calypso (KEMAR) | Tight, musical nearfield studio; all-around Stereo daily driver |
| 3 | `Studio - BBC · 7.1.4` | `22ch / 336 ms` | BBC R&D ITU-R BS.1116 | Crisp true-3D reference control room; Atmos music & vocal benchmark |
| 4 | `Studio - WDR · 7.1` | `14ch / 500 ms` | WDR Control Room 7 | Slightly airier broadcast studio; jazz, chamber music, rock |
| 5 | `Studio - Salford · 7.1` | `14ch / 500 ms` | Univ. of Salford Listening Room | Widest, most open Studio room; live recordings & relaxed listening |
| 6 | `Cinema - ASH Focus · 7.1.4` | `22ch / 500 ms` | ASH R32 focused cinema | Focused imaging with measured height channels; Atmos music & dialogue |
| 7 | `Cinema - ASH Hall · 7.1.4` | `22ch / 500 ms` | ASH R32 cinema hall | Richer theater envelopment; cinematic movies & orchestral scores |
| 8 | `Cinema - ASH Wide · 7.1.4` | `22ch / 500 ms` | ASH R35 Studio C (4.0 m) | Wide screen scale & depth; large-scale Atmos blockbusters |
| 9 | `Hall - WDR · 7.1` | `14ch / 800 ms` | WDR Small Broadcast Studio | Authentic 800 ms concert-hall decay; symphonies, classical, opera |

### 4.3 Tuning Stereo Layout, Center Focus & Room Tail
- **`Layout`**:
  - `Off`: Disables Layer 1 spatial rendering while **keeping Layer 2 Audio Unit EQ active** (ideal for auditioning headphone EQ alone).
  - `Nearfield`: Sharpest imaging (`L/R` or `L/C/R` with `Center Focus`), recommended for most Stereo music.
  - `Surround 4.0` / `Surround 6.0`: Gently expands ambient/side content into virtual surround speakers for wider envelopment.
- **`Center Focus`** (default on for 7.1 / 7.1.4 BRIRs): Anchors `> 200 Hz` center vocals to the BRIR's real `0°` center speaker while keeping `< 200 Hz` bass locked in `L/R`, removing the `1–2.5 kHz` phantom-center comb-filter dip.
- **`Room Tail`** (5 pure time-scale tiers):
  - `Min · 32 ms` — Direct sound + earliest reflection only.
  - `Short · 100 ms` — Compact early reflections, tight bass transients.
  - `Medium · 220 ms` — Balanced control-room decay (great everyday Stereo default).
  - `Long · 450 ms` — Covers full decay of Studio and Cinema presets.
  - `Full · 1.0 s` — Preserves full `800 ms` `Hall - WDR` and long personal BRIR tails without zero-padding shorter files.

## 5. Layer 2 Headphone Calibration (`ZL Equalizer 2`) & Per-Device Profiles

1. Select `Plugin ▸ ZL Audio: ZL Equalizer 2` and press **`⌘E`** to open its floating window.
2. Load a minimum-phase B&K 5128 JSON preset for your headphone and verify:
   - **Filter Structure = `Minimum Phase`** (zero latency, no pre-ringing)
   - **Dynamic EQ = Off** and **Auto Gain (AGC) = Off**
   - **Preamp includes at least `2.0 dB` ISP headroom**
3. **Auditioning EQ cleanly**: Keep global `Bypass` off, set `Stage ▸ Layout` to `Off`, and toggle the plugin's power icon to compare raw vs. calibrated timbre directly.
4. **Per-Device Isolation**: Switching between wired headphones, AirPods Max, AirPods Pro, or desktop DACs automatically restores each device's saved plugin state, BRIR room, `Room Tail`, `Atmos Gain`, and `Output Gain`.
5. **Advanced Calibration Guides**:
   - Generate custom B&K 5128 presets with AI: [Headphone EQ AI Prompt Guide](HEADPHONE_EQ_AI_PROMPT_GUIDE.md).
   - Fine-tune by ear against a reference headphone: [Headphone A/B Matcher Guide](HEADPHONE_AB_MATCHER_GUIDE.md).

## 6. Signal Monitor & Gain Staging

Press **`⌘M`** to open the pinnable, resizable **Signal Monitor** (`348×216` to `820×460`; `0.0%` idle CPU overhead when closed):

- **Header**: Active DSP chain summary, live sample rate, and hardware buffer latency (`ms`).
- **Spatial Stage View**:
  - **Atmos 7.1.4 Active**: 7 outer Bed micro-bars (`C / L / R / Ls / Rs / Lb / Rb`), 4 inner concentric Height orbs (`Tfl / Tfr / Trl / Trr`), and an independent `120 Hz` post-LPF `LFE` bar.
  - **Stereo Active (Dynamic Virtual Speakers)**: Automatically reflects the live DSP topology—passthrough `L/R` when `Off`/Bypassed; front arc `L/R` or `L/C/R` (`Center Focus`) in `Nearfield`; 4–7 speaker polar ring in `Surround 4.0` and `Surround 6.0`.
- **Output & Gain Readouts**:
  - Stereo output peak bars with `1.5 s` peak hold and numeric peak `dBFS`.
  - **`Clean / Clip` badge**: Turns orange (`Clip · N`) if the `-0.3 dBFS` soft-clipper engages; click to reset.
  - **`Gain Delta` & `Match Dry Level`**: Shows live loudness difference vs. Bypass; click `Settings ▸ Output Gain ▸ Match Dry Level` for one-click peak-protected loudness matching (`-2.0 dBFS` ceiling).
  - **`Atmos Gain`**: Balances Dolby Atmos loudness against Stereo tracks independently without altering Bypass reference.

## 7. Shortcuts, Status LEDs & FAQ

### Shortcuts
- **`Option + Left-Click`** or **Right-Click** menu bar icon: Instant **Bypass** A/B toggle
- **`⌘B`**: Toggle Bypass
- **`⌘E`**: Show / Hide Audio Unit UI
- **`⌘M`**: Show / Hide Signal Monitor
- **`⌘R`**: Reconnect audio engine
- **`⌘Q`**: Quit AudioStage

### Menu Bar Status Dot Colors
- **Green**: Stereo engine active
- **Teal**: Discrete Atmos 7.1.4 active
- **Orange**: Bypass active (dry reference)
- **Blue**: Auto Standby (`0.0% CPU` after 30 s of silence)
- **Gray**: Passthrough (device not enabled) or waiting for audio
- **Red**: Permission required or audio device error

### FAQ
- **No sound or only Stereo in `Atmos 7.1.4` mode?**
  1. Confirm `BlackHole 16ch` is installed and you **rebooted your Mac** afterward.
  2. Set Apple Music `Settings ▸ Playback ▸ Dolby Atmos` to **Always On**, then restart playback of an Atmos track.
  3. Verify **System Audio Recording** permission under `System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording`.
- **Apple Music 96 kHz Lossless isn't switching automatically?**
  Ensure `Settings ▸ Auto Sample Rate` is enabled and your DAC supports the target rate (unsupported rates fall back to the nearest integer-divisor rate).
- **Seeing occasional orange `Clip` indicators on loud tracks?**
  `v3.7.0` includes `-3.5 dB` transient headroom inside `BRIR Auto Level`. If heavy bass EQ still triggers occasional clips, lower your plugin `Preamp` by `1–2 dB` or trim `Settings ▸ Output Gain`.

For acoustic standards, measurement logs, and developer docs, see the [Documentation Hub](../README.md).
