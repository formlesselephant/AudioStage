# AudioStage v3.8.0 Complete User Guide & Options Reference

English | [简体中文](COMPLETE_USER_GUIDE_CN.md) | [Docs Hub](../README.md)

This guide is organized into **three progressive layers**:
- **Layer 1 — Rendering Architecture & Acoustic Principles**: How AudioStage's decoupled two-layer acoustics, zero-driver capture, MIMO BRIR convolution, and `v3.8.0` DSP safeguards work under the hood.
- **Layer 2 — Basic Setup & Everyday Operations**: Step-by-step installation, permissions, Stereo & Dolby Atmos 7.1.4 setup, choosing among the 9 BRIR presets, and Layer 2 headphone EQ.
- **Layer 3 — Advanced Operations & Complete Options Reference**: A comprehensive walkthrough of **every menu item, submenu, Signal Monitor readout, and advanced workflow** in AudioStage.

---

# Layer 1: Rendering Architecture & Acoustic Principles

## 1.1 Route B Two-Layer Decoupled Acoustic Architecture

Traditional spatializers often bake headphone-specific EQ into room filters, breaking timbre whenever you switch headphones. AudioStage enforces a strict **Route B two-layer separation**:

```mermaid
flowchart LR
    S["Source: Stereo Capture / Atmos 7.1.4 (BlackHole 16ch)"] --> R["Real-Time Auto Stereo / Multichannel Router"]
    R --> L1S["Layer 1 (Stereo): Layout + 5:3 Center Focus + UPOLS MIMO BRIR"]
    R --> L1A["Layer 1 (Atmos 7.1.4): 12ch UPOLS MIMO BRIR + 120 Hz LFE + Atmos Gain"]
    L1S --> L2["Layer 2: Post-Convolver Audio Unit Slot (None or ZL Equalizer 2)"]
    L1A --> L2
    L2 --> OG["Output Gain (0.0 dB Bypass / Linear Trim / Match Dry Level)"]
    OG --> LIM["2.0 ms Lookahead Transparent Peak Limiter (-1.0 dBFS ISP + Auto Clip Guard)"]
    LIM --> OUT["Physical DAC / Headphones"]
```

- **Layer 1 (Spatial Rendering)**: Handles binaural localization cues (ITD, ILD, pinna cues) and real physical room reflections only—zero headphone-specific EQ coloration baked in.
- **Layer 2 (Headphone Calibration)**: Sits after the convolver via a native macOS `aufx` Audio Unit slot for **minimum-phase** headphone equalization (recommended target: `B&K 5128 DF + -0.8 dB/oct Tilt`), delivering consistent out-of-head externalization and timbre across every headphone you own.
- **Independent Dual-Path & Per-Device Isolation**: Stereo and Atmos 7.1.4 each store their own `Engine` and `Room Tail`, and AudioStage persists a complete profile independently per physical output device.

## 1.2 Dual-Mode Lossless Capture & Seamless Auto-Routing

- **Stereo Capture (Core Audio Process Tap)**: Captures system-wide or per-app stereo audio natively inside macOS with **zero virtual audio drivers**.
- **Atmos 7.1.4 (16-Channel Process Tap + Volume Mirroring)**:
  - Routes macOS output to `BlackHole 16ch` (auto-configured to Apple's 16-channel 7.1.4 layout) and taps full-scale 0 dBFS 12-channel discrete audio (`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`) before driver attenuation.
  - **Zero microphone permission and zero orange mic indicator**; keyboard volume and mute keys mirror live onto your physical DAC without double attenuation.
- **Real-Time Stereo / Multichannel Detection**: On mixed Apple Music playlists, AudioStage monitors surround/center/height energy with `0 ms` attack into Atmos 7.1.4, a `1.5 s` AutoMix tail hold, and a `40 ms` S-curve crossfade back to Stereo.

## 1.3 Native Zero-Latency MIMO UPOLS Convolution & `v3.8.0` Core DSP

Built on Apple Accelerate `vDSP_DFT_zrop` uniform partitioned overlap-save (UPOLS) convolution, AudioStage includes five key acoustic engines:

1. **Load-Time Global Center `0°` Symmetrization & Phase Alignment (New in `v3.8.0`)**:
   - Measured real-room BRIR center channels (`C→L / C→R`) often contain tens of microseconds of residual ITD or upper-mid ILD bias from dummy-head placement or room asymmetry, causing center vocals to pull left or right when Stereo `Center Focus` is active.
   - At **BRIR load time** (zero real-time CPU overhead, zero edits to `.wav` files on disk), AudioStage automatically removes `C→L/C→R` residual ITD (`200–1500 Hz`), symmetrizes the `0–10 ms` direct arrival with a `5 ms` cosine blend (fully preserving `> 15 ms` late-reverb stereo decorrelation), and verifies polarity + sub-sample phase alignment against the `FL + FR` phantom center arrival.
2. **`Center Focus` 5:3 Linear Matrix (Upgraded in `v3.8.0`)**:
   - Keeps `< 200 Hz` bass 100% locked in `FL / FR` for tight punch while routing `> 200 Hz` Mid content at a **`5:3` ratio (`FrontMid = 0.780`, `Center = 0.468`)** between `FL/FR` and the real `0°` center speaker `C`.
   - Eliminates the classic `1–2.5 kHz` phantom-center comb-filter dip, pushes hard-panned opposite-channel bleed down to `-19.2 dB`, and holds mean ON/OFF vocal loudness delta across all 9 presets to **`-0.03 dB`**.
3. **Constant-Power Mid/Side Surround Expansion (`Surround 4.0 / 6.0`)**:
   - Complementary `200 Hz` bass-locked crossover steers high-band Side energy into the BRIR's native `Ls/Rs/Rls/Rrs` speakers under strict constant-power conservation (`gFront² + gSide² + gRear² = 1.0`)—zero loudness jump and zero artificial long-delay smear.
4. **Click-Free Zero-Stop Transitions**:
   - `45 ms` lock-free dual-engine true crossfade when changing BRIR rooms, `Room Tail`, or `BRIR Auto Level`; zero-stop mute-window swap for `Built-in` or Audio Unit changes; `35 ms` S-curve fade-out + `30 ms` pure-zero DMA drain before tearing down aggregate devices.
5. **Stage 3 Transparent Lookahead Limiter & `Auto Clip Guard` (New in `v3.8.0`)**:
   - Replaces traditional nonlinear `tanh` soft-clipping with a **`2.0 ms` lookahead, stereo-linked, zero-overshoot peak limiter**: **`-1.0 dBFS`** ceiling (1.0 dB DAC inter-sample peak headroom), **`-0.1 dBFS`** final safety backstop, **`50–180 ms`** adaptive release to prevent pumping, and **bit-perfect pass-through** (zero multiplication, zero harmonic distortion) whenever peaks stay below ceiling.
   - Paired with **`Auto Clip Guard`**: when `Output Gain > 0.0 dB` and loud pop dynamics drive limiter GR past `1.5 dB` (or hit the backstop), AudioStage gently trims `Output Gain` by `0.5–2.0 dB` per `600 ms` cooldown down to a **`0.0 dB`** floor.

---

# Layer 2: Basic Setup & Everyday Operations

## 2.1 Install AudioStage

### Option A: Download Prebuilt App (Recommended)
1. Download `AudioStage-v3.8.0-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases), unzip it, and move `AudioStage.app` to `/Applications/`.
2. Remove the macOS quarantine flag once (ad-hoc signed open-source build):
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
3. Launch **AudioStage** from `/Applications/` or Spotlight.

> **Mainland China Offline Bundle (~16 MB)**: If GitHub is slow or blocked, download `AudioStage-v3.8.0-Offline-arm64.zip` (app + 9 BRIRs + offline `BlackHole 16ch` & `ZL Equalizer 2` AU + complete offline docs + one-click installer) from **[Lanzou Cloud](https://wwbwb.lanzouc.com/b01jtn2uwd)** (password: **`hp5c`**).

### Option B: Build from Source
Requires only Xcode Command Line Tools (`xcode-select --install`):
```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

## 2.2 Install Optional Dependencies (`BlackHole 16ch` + `ZL Equalizer 2`)

For **native 12-channel Dolby Atmos 7.1.4** or **Layer 2 headphone calibration**, run:
```bash
./Scripts/install-deps.sh
```
**Reboot your Mac after installing `BlackHole 16ch`** so Core Audio HAL registers the virtual driver. Skip this step if you only need zero-driver Stereo Capture without a post-EQ plugin.

## 2.3 First-Run Permissions & Ear-Safe Initial Volume

1. Connect your headphones or DAC, click the AudioStage menu bar icon, and check **`Enable on This Device`**.
2. Approve macOS **System Audio Recording Only** when prompted (if missed, click `Open Privacy Settings` at the top of the menu).
3. **Ear-Safe `42%` First-Device Volume**: The first time AudioStage manages a previously unseen output device, it safely initializes volume to **`42%`** so a default 100% slider never blasts your ears. Returning devices always preserve your preferred volume.

## 2.4 Quick Routing: Stereo & Dolby Atmos 7.1.4

- **Everyday Stereo**: Choose `Source ▸ All System Audio` (keep `Exclude Calls` enabled so conferencing apps stay unspatialized).
- **Native Multichannel (`Atmos 7.1.4`)**:
  1. Select `Source ▸ Atmos 7.1.4` (AudioStage automatically configures `BlackHole 16ch` to 16-channel 7.1.4—no Audio MIDI Setup needed).
  2. In **Apple Music**, set `Music ▸ Settings ▸ Playback ▸ Dolby Atmos` to **Automatic**. With **Always On**, Music can mix Atmos down to two channels before AudioStage receives it.
  3. Use your Mac keyboard volume keys normally; Stereo tracks in mixed playlists switch automatically.

## 2.5 Install & Choose Among the 9 Production BRIR Presets

1. Download and unzip the BRIR presets pack from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases).
2. Click `Stage ▸ Open BRIR Folder` (`~/Library/Application Support/AudioStage/BRIRs/`) and drop the 9 `.wav` files inside.
3. Pick a room under `Stage ▸ Engine ▸ BRIR Presets` (ordered from driest to most spacious):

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

**Recommended Starting Pairings**:
- **Stereo Music**: `Layout: Nearfield` + `Engine: Studio - Calypso` + `Room Tail: Medium (220 ms)` + `Center Focus: On`.
- **Atmos Music / Cinema**: `Engine: Studio - BBC` (music) or `Cinema - ASH Focus / Hall` (movies) + `Room Tail: Full (1.0 s)`.

## 2.6 Layer 2 Headphone Calibration Quick Start (`ZL Equalizer 2`)

1. Select `Plugin ▸ ZL Audio: ZL Equalizer 2` and press **`⌘E`** to open its floating window. Its colours follow the system's light or dark appearance; the plugin's settings file is shared with other apps that host it.
2. Load your minimum-phase B&K 5128 JSON preset and verify:
   - **Filter Structure = `Minimum Phase`** (zero latency, no pre-ringing)
   - **Dynamic EQ = Off** and **Auto Gain (AGC) = Off**
   - **Preamp includes at least `2.0 dB` headroom**
3. **Pure EQ Audition**: Leave global `Bypass` off, set `Stage ▸ Layout` to `Off` (disables convolution while keeping EQ active), and toggle the plugin's power icon to compare raw vs. calibrated timbre.

## 2.7 Everyday Shortcuts

- **`Option + Left-Click`** or **Right-Click** menu bar icon: Instant **Bypass** A/B toggle
- **`⌘B`** Bypass · **`⌘E`** Open/Hide Plugin UI · **`⌘M`** Signal Monitor · **`⌘R`** Reconnect · **`⌘Q`** Quit

---

# Layer 3: Advanced Operations & Complete Options Reference

This layer documents **every single menu item, submenu, Signal Monitor indicator, and advanced workflow** in exact top-to-bottom menu order.

## 3.1 Menu Bar Icon & Header Card

- **Icon Opacity**: 100% opaque when active, 45% in Bypass / Standby / Passthrough, 35% when waiting or errored. Right-click toggles Bypass.
- **Status Header Card**:
  - Top row shows the active physical output device; if the `-0.1 dBFS` hard safety backstop was ever tripped, an orange **`Clip`** badge appears on the right—click it to clear the counter.
  - Bottom row shows the **6-color status dot**:
    - **Green**: Stereo engine active (or Atmos EQ-Only mode)
    - **Teal**: Discrete Atmos 7.1.4 active
    - **Orange**: `Bypass` dry reference active
    - **Blue**: `Auto Standby` (`0.0% CPU` after 30 s silence; wakes instantly on audio)
    - **Gray**: Passthrough (device not enabled) or waiting for audio
    - **Red**: Permission missing or audio device initialization error
- **`Open Privacy Settings`** (shown only when permission is missing): Jumps straight to `System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording`.

## 3.2 Device Enablement & Bypass

- **`Enable on This Device`**: Enables or disables AudioStage management for the **currently connected physical output device**. Disabled devices (e.g., built-in Mac speakers) stay untouched; enabled devices automatically recall their dedicated Per-Device Profile upon reconnect.
- **`Bypass (⌘B)`**: Bypasses **Layer 1 spatial engine**, **Layer 2 AU plugin**, **Output Gain**, and the **lookahead limiter** simultaneously, delivering untouched dry audio for true A/B comparison.
  - *Vs. `Stage ▸ Layout ▸ Off`*: `Layout: Off` disables only Layer 1 spatial rendering while **keeping Layer 2 AU EQ and Output Gain active**—ideal for auditioning headphone EQ alone.

## 3.3 `Source ▸` (Complete Source Routing Options)

| Option | Behavior & Use Case |
| :--- | :--- |
| **`All System Audio`** | Captures all macOS stereo system audio (default Stereo Capture mode). |
| **`Exclude Calls`** | Available under `All System Audio` (default on). Automatically excludes Zoom, FaceTime, Teams, Discord, Webex, Slack, and similar conferencing apps from spatialization. |
| **App List (`Selected Apps`)** | Lists active and common audio apps (actively playing apps show `· Playing`). Checking one or more apps switches to `Selected Apps` mode; unchecking all returns to `All System Audio`. |
| **`Atmos 7.1.4`** | Appears under `Multichannel` when `BlackHole 16ch` is installed. Configures `BlackHole 16ch` to 16-channel 7.1.4 discrete capture while auto-switching seamlessly for stereo tracks. |

## 3.4 `Stage ▸` (Complete Spatial Engine Options)

When `Source` is set to **`Atmos 7.1.4`**, `Stage ▸` separates into **`Stereo`** and **`Atmos 7.1.4`** sections with a live **`· Active`** indicator on whichever path is currently rendering (each path saves its own `Engine` and `Room Tail`).

### 3.4.1 `Layout ▸` (Stereo Path)
- **`Off`**: Disables Layer 1 spatial rendering while keeping Layer 2 AU EQ and Output Gain active.
- **`Nearfield`**: Sharpest stereo monitoring. Feeds `FL / FR` only when `Center Focus` is off (2 FFTs, lowest CPU), or `FL / FR / C` when `Center Focus` is on.
- **`Surround 4.0`**: Locks `< 200 Hz` in `FL / FR` and constant-power steers high-band Side content to rear surround speakers `Rls / Rrs` (requires 7ch / 14ch / 22ch BRIR; disabled on 4ch BRIRs).
- **`Surround 6.0`**: Locks `< 200 Hz` in `FL / FR` and constant-power steers high-band Side content across `Ls / Rs / Rls / Rrs` for full horizontal surround envelopment.
- **`Wide Envelopment`**: Enabled only in `Surround 4.0 / 6.0`. Increases surround Side/Rear constant-power steering weights (`0.50 → 0.65` in 4.0; `0.42/0.36 → 0.52/0.48` in 6.0) while preserving exact `0.000 dB` total energy conservation.

### 3.4.2 `Engine ▸` (Independent for Stereo & Atmos)
- **`Built-in`**: Zero-file built-in engines (BS2B + Apple `AUSpatialMixer` for Stereo; 12-channel Hybrid HRTF for Atmos).
- **`BRIR Presets`**: Lists the 9 verified production rooms in `~/Library/Application Support/AudioStage/BRIRs/`, ordered from dry to spacious.
- **`BRIR Personal`**: Scans `BRIRs/Personal/` for your own imported or personalized HRTF/BRIR files.

### 3.4.3 `Room Tail ▸` (Independent for Stereo & Atmos)
Active whenever a BRIR (non-`Built-in`) is selected. Five pure time-scale tiers with smooth cosine fade-out (never zero-pads shorter files):
- **`Min · 32 ms`** — Direct sound + earliest reflection only.
- **`Short · 100 ms`** — Tight studio early reflections for fast transients.
- **`Medium · 220 ms`** — Balanced control-room decay (default Stereo setting).
- **`Long · 450 ms`** — Covers the full decay body of Studio and Cinema presets.
- **`Full · 1.0 s`** — Default Atmos setting; preserves the full `800 ms` decay of `Hall - WDR` and long personal BRIRs.

### 3.4.4 `Center Focus`
- Available on Stereo whenever a 7.1 or 7.1.4 BRIR is loaded and `Layout != Off` (default on).
- Combines the `v3.8.0` **`5:3` linear matrix** (`FrontMid = 0.780`, `Center = 0.468`) with **load-time Center `0°` symmetrization & phase alignment** to lock vocals dead-center without collapsing stereo width.

### 3.4.5 `BRIR Auto Level`
- Default on. Normalizes loaded BRIRs to a unified broadband loudness reference with **`-3.5 dB` transient headroom** so switching rooms stays level-matched and clip-free. Disable only if you want raw unity gain on manually calibrated custom BRIRs.

### 3.4.6 `Import BRIR...` & `Open BRIR Folder`
- **`Import BRIR...`**: Copies selected `.wav`, `.aiff`, or `.caf` files into `BRIRs/Personal/` and refreshes the menu immediately.
- **`Open BRIR Folder`**: Opens `~/Library/Application Support/AudioStage/BRIRs/` in Finder.
- **Supported BRIR Channel Layouts**: `4ch` (2.0 stereo), `7ch` (HeSuVi mirrored 7.1), `14ch` (standard HeSuVi 7.1), and `22ch` (discrete Atmos 7.1.4 with measured height pairs).

## 3.5 `Open Plugin (⌘E)` & `Plugin ▸` (Layer 2 Audio Unit)

- **`Open <Plugin Name> (⌘E)`**: Opens or focuses the active plugin's pinnable floating window.
- **`Plugin ▸`**: Choose **`None`** (zero CPU/latency) or any installed macOS `aufx` Audio Unit. Full plugin state (`fullState`) is persisted per physical output device, and crash-invalidation auto-bypass protects playback if a third-party plugin crashes.

## 3.6 `Signal Monitor (⌘M)` (Complete Readout Reference)

Freely resizable (from `340×284`) and pinnable. It stops drawing in silence and does nothing while closed or covered.

- **Two views**: the cube or circle button in the title bar switches between the room and the view from above. The choice is remembered.
  - **Room**: seen from behind the listening point. Pins grow out of the walls and ceiling where the sound comes from, and longer means louder. Bass (the `LFE` channel, or the lows of a stereo mix) raises waves on the floor. The circle on each speaker grows with its level.
  - **Top view**: one shape that leans toward the sound. Overhead sound is a firmer tone inside it, and bass is the firmest tone, growing from the centre.
- **Speakers**: `7.1.4` shows all 11 speakers. Stereo shows the speakers of the chosen room. With `Stage` off or in Bypass, stereo shows only left and right.
- **Eye button**: hides the sound field and keeps the speakers.
- **Pointer over the window**: shows channel names, the full DSP chain, sample rate, latency, `DSP Load`, peak and `Gain Delta`.
- **Output & Safety Footer**:
  - Stereo `L / R` peak bars with `1.5 s` peak-hold markers and numeric `dBFS`.
  - **3-State Safety Badge (`v3.8.0`)**:
    - **Green `Clean`**: Peaks below `-1.0 dBFS`; limiter is in bit-perfect pass-through.
    - **Teal/Amber `Limit · -X.X dB`**: `2.0 ms` lookahead limiter is transparently catching peaks and reporting live smoothed gain reduction (GR) with zero clipping distortion.
    - **Orange `Clip · N`**: Only appears if an unexpected spike reaches the `-0.1 dBFS` backstop; click to reset.
  - **`Gain Delta`**: Live wet-vs-dry loudness difference (`±X.X dB`).
  - **`DSP Load`**: Real-time render callback utilization percentage.

## 3.7 `Settings ▸` (Complete System & Gain Options)

### 3.7.1 `Output Gain ▸` (Post-EQ Output Trim & Clip Protection)
- **`Match Dry Level` (Hardened in `v3.8.0`)**: One-click loudness matching using a **`3.5 s`** measurement window and a **`-3.5 dBFS` peak safety ceiling** so matched tracks maintain headroom through loud choruses.
- **`Reset · 0.0 dB`**: Restores `0.0 dB` bit-perfect pass-through.
- **`Auto Clip Guard` (New in `v3.8.0`, default on)**: Active whenever `Output Gain > 0.0 dB`; if limiter GR exceeds `1.5 dB` (or backstop clips), automatically trims `Output Gain` by `0.5–2.0 dB` per `600 ms` cooldown down to a **`0.0 dB`** floor (never reduces manual negative trims).
- **Manual Presets**: `-6.0 dB` to `+6.0 dB` steps; non-preset values computed by `Match Dry Level` appear at the bottom as `Matched · ±X.X dB`.

### 3.7.2 Additional Settings
| Option | Behavior & Mechanics |
| :--- | :--- |
| **`Auto Sample Rate`** | Tracks Apple Music Lossless / Hi-Res sample rate changes (`44.1–192 kHz`) automatically, falling back to the nearest integer-divisor rate supported by your DAC when needed. |
| **`Auto Standby`** | Default on. Releases audio capture after 30 s of silence (`0.0% CPU`, blue status dot) and wakes instantly when playback resumes. |
| **`Atmos in Stereo Mode ▸`** | Applies only when `Source` is Stereo Capture and Apple Music plays an Atmos track: `EQ Only` (keeps Layer 2 EQ while bypassing Stereo spatializer to avoid double-spatialization) or `Passthrough`. |
| **`Atmos Gain ▸`** | Pre-EQ multichannel trim (`-6 dB` to `+4 dB`, default `0 dB`) to match quieter Dolby Atmos mixes against Stereo tracks without affecting Bypass reference. |
| **`Launch at Login`** | Native macOS `SMAppService` login-item registration. |
| **`Reconnect (⌘R)`** | Rebuilds Core Audio aggregate devices and Process Taps cleanly without quitting AudioStage. |
| **`Quit AudioStage (⌘Q)`** | Runs `35 ms` S-curve fade-out + `30 ms` DMA drain, releases taps, and restores your physical output device cleanly. |

## 3.8 Advanced Workflows & Troubleshooting

### 1. Four-Stage Gain Staging for Loud Pop & Electronic Masters
1. Keep **`Stage ▸ BRIR Auto Level`** enabled (`-3.5 dB` transient headroom).
2. Set **`ZL Equalizer 2` `Preamp`** to cover max positive EQ boost plus `2.0 dB` headroom.
3. During a loud chorus, run `Settings ▸ Output Gain ▸ Match Dry Level` (`3.5 s` window, `-3.5 dBFS` peak cap).
4. Leave **`Auto Clip Guard`** enabled: quiet/moderate passages remain bit-perfect (`Clean`), isolated hot transients are caught transparently (`Limit · -X.X dB`), and sustained positive-gain overload trims down gracefully.

### 2. Custom Headphone Calibration Workflows
- Build custom minimum-phase B&K 5128 `ZL Equalizer 2` JSON presets with AI: [Headphone EQ AI Prompt Guide](HEADPHONE_EQ_AI_PROMPT_GUIDE.md).
- Fine-tune by ear against a reference headphone: [Headphone A/B Matcher Guide](HEADPHONE_AB_MATCHER_GUIDE.md).

### 3. Troubleshooting FAQ
- **No sound or Stereo-only in `Atmos 7.1.4` mode?**
  1. Confirm `BlackHole 16ch` is installed and you **rebooted your Mac** afterward.
  2. Set Apple Music `Settings ▸ Playback ▸ Dolby Atmos` to **Automatic**, then restart Music and play an Atmos track. If only L and R light up in the monitor, Music is mixing down to two channels.
  3. Confirm **System Audio Recording** permission under `System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording`.
- **Seeing frequent `Limit · -3 dB` or `Auto Clip Guard` step-downs?**
  Your upstream gain (usually AU plugin `Preamp` or high positive `Output Gain`) lacks headroom. Reduce plugin `Preamp` by `2 dB` or reset `Output Gain` to `0.0 dB` and re-run `Match Dry Level`.
- **Sample rate switch hiccup on an external USB DAC?**
  Ensure `Settings ▸ Auto Sample Rate` is enabled; press **`⌘R`** (`Reconnect`) to re-lock the DAC clock cleanly.

For acoustic standards, blind-test logs, and developer guides, visit the [Documentation Hub](../README.md).
