# AudioStage User Guide

English | [简体中文](COMPLETE_USER_GUIDE_CN.md) | [Docs Hub](../README.md)

This guide describes `v3.12.1`: Apple Silicon, macOS 27.0 or later. On macOS 15 to 26, use the older `v3.8.0`, whose menus differ.

## 1. How It Works

AudioStage captures the Mac's audio, places it in a room, runs one Audio Unit plugin, and sends the result to your DAC or headphones.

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

The room handles space; headphone correction belongs in the plugin. Changing headphones then means changing the EQ, not the room.

### How Surround 7.1.4 Works

Stereo music has only two channels. `Surround 7.1.4` estimates, in eight frequency bands, where each sound sits and how diffuse it is, then spreads it over 11 virtual speakers: three in front, four at the sides and back, four overhead.

```mermaid
flowchart LR
    IN["Stereo music"] --> AN["Analysis in 8 bands"]
    AN --> SF["Sound field with direction and height"]
    SF --> SP["11 virtual speakers"]
    SP --> SO["Focused or Spacious sound"]
    SO --> RM["Room"]
```

- Vocals and other centered sounds stay mostly in front. The ambience moves around and above you.
- It runs live on any stereo source, needs no analysis of the song beforehand, and adds about 9 ms of delay.
- It is an estimate from two channels, not a replacement for a real Atmos mix. Atmos tracks played through the Atmos source keep their own channels.

## 2. Install

### Download

1. Download `AudioStage-v3.12.1-arm64.zip` from [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases), unzip it, and move `AudioStage.app` to `/Applications/`.
2. Remove the macOS quarantine flag once (ad-hoc signed, not notarized):
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
3. Launch **AudioStage** from `/Applications/` or Spotlight.

> **Mainland China Offline Bundle**: If GitHub is slow or blocked, download `AudioStage-v3.12.1-Offline-arm64.zip` (app, 12 rooms, `ZL Equalizer 2` AU, offline docs, one-click installer) from **[Lanzou Cloud](https://wwbwb.lanzouc.com/b01jtn2uwd)** (password: **`hp5c`**). `BlackHole 16ch` is not included: for Atmos 7.1.4, install it from [the official site](https://existential.audio/blackhole/) (the installer shows the page and can open it).

### Build from Source

Requires Apple Silicon and Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

### Optional Dependencies

For Atmos or headphone EQ, run:

```bash
./Scripts/install-deps.sh
```

It installs `BlackHole 16ch` (through Homebrew) and the `ZL Equalizer 2` Audio Unit. Reboot after installing BlackHole.

## 3. First Run

1. Connect your headphones or DAC and click the menu bar icon.
2. Click **Enable on This Device**. Outputs you have not enabled keep their normal system sound.
3. Allow system audio recording when macOS asks. If you missed it, click **Open Privacy Settings** in the panel.

When AudioStage takes over an output whose volume is set very high, it lowers it to about two thirds. A DAC without software volume keeps its own level.

## 4. The Control Panel

Click the menu bar icon. The panel stays open while you make several changes. The top shows the output device, a status line and a switch; turning the switch off is Bypass.

### Source

- **All System Audio**, with **Exclude Calls** to leave call and meeting apps untouched.
- One or more **apps** from the list.
- **Atmos 7.1.4**, shown when BlackHole 16ch is installed (see section 8).

### Headphones (presets)

A preset holds the plugin and its settings, and the Stage setup (rooms, tail, layout, sound, Center Focus). Gains stay with the output device.

- **Save as New Preset…** creates one. Pick a name from the list to switch.
- After a change, **Save** appears beside the name. Switching away with unsaved changes asks first.
- **Save Changes**, **Rename…** and **Delete…** act on the current preset; a deleted preset goes to the Trash.
- **Export Presets…** writes all presets to one file; **Import Presets…** adds them on this or another Mac. Room files and plugins are not included; you are told what is missing.

### Plugin

Choose **None** or an installed Audio Unit effect. **Open** (`⌘E`) shows its window, which can be pinned on top. The Audio Unit keeps its settings per output device.

For headphone EQ with `ZL Equalizer 2`: use minimum phase, leave dynamic EQ and auto gain off, and leave enough preamp headroom for your boosts.

### Stage

Pick a room directly: **Built-in**, **Virtual**, **Rooms**, or **Personal**. The arrow button opens more options:

- **Mode** (Atmos source only): `Stereo` or `Atmos`, to set up the two rooms separately.
- **Tail**: `Min`, `Short`, `Medium`, `Long`, `Full`.
- **Layout** (stereo): `Off` disables the room but keeps the plugin. `Nearfield` plays through two front speakers. `Surround 7.1.4` spreads the music over all of the room's speakers. Choosing a room while the layout is `Off` turns on `Nearfield`.
- **Sound** (with `Surround 7.1.4`): `Focused` keeps vocals and the front firm. `Spacious` makes a larger space with a looser front.
- **Moving Speakers** (in the three `Ideal` rooms, with an Atmos source or `Surround 7.1.4`): off by default. A sound between two speakers normally comes from both of them and can turn vague. This gives it a virtual speaker of its own, in the direction it comes from, that moves along with it. It adds just under 30 ms of delay, and very wide stereo mixes may sound wider still.
- **Center Focus** (with `Nearfield`): steadier center vocals, for rooms with a center speaker.

`Surround 7.1.4` needs a room with surround speakers, so it is not available with **Built-in**. The choice is kept: until you pick a room that supports it, music plays in `Nearfield`. In a 7.1 room, which has no overhead speakers, the overhead sound is folded into the others.

### Output Gain and Atmos Gain

- **Output Gain** (−12 to +12 dB) is applied after the plugin.
- **Match** listens for a few seconds and sets Output Gain so processed sound is about as loud as Bypass. Play music while it runs.
- **Atmos Gain** (−6 to +10 dB) appears with the Atmos source and lifts quiet multichannel material.
- The arrow icon beside a value resets it to 0 dB.

A limiter holds peaks below clipping.

### Monitor, Settings, Quit

See sections 6 and 7. **Quit** returns the Mac to normal sound.

## 5. Bypass and Shortcuts

**Right-click** or **Option-click** the menu bar icon to switch Bypass.

| Keys | Action |
| :--- | :--- |
| `⌘B` | Bypass |
| `⌘E` | Open the plugin window |
| `⌘M` | Signal Monitor |
| `⌘R` | Reconnect |
| `⌘,` | Settings |
| `⌘Q` | Quit |
| `Esc` | Close the panel or Settings |

Shortcuts work while an AudioStage window has the keyboard; `⌘R` and `⌘,` need the panel. `⌘W` closes the other windows.

Status dot: **green** stereo, **teal** Atmos, **orange** Bypass, **blue** standby, **gray** passthrough or waiting, **red** a problem.

## 6. Settings

| Option | What it does |
| :--- | :--- |
| `Use AudioStage on …` | Enable or disable the current output |
| `Reconnect` | Restart processing |
| `Match sample rate to the track` | Follow Apple Music's sample rate (not in Atmos) |
| `Stand by when nothing plays` | Release audio after a silence; resumes on playback |
| `Lower Output Gain when it clips` | Trim a positive Output Gain that keeps hitting the limiter |
| `Match room loudness` | Keep rooms at comparable levels |
| `Import Room…`, `Open Rooms Folder` | Manage room files |
| `Atmos in stereo` | For Apple Music Atmos tracks with a stereo source: `Plugin Only`, `Full Passthrough` or `Full Processing` |
| `Launch at login` | Start with the Mac (app must be in Applications) |

## 7. Signal Monitor

A resizable window showing the sound around you. Its title gives the mode and room, or why nothing plays. Point at it to see speaker names, the processing chain, sample rate, delay, load and peak. The title bar buttons pin it on top, switch between room and top view, and hide the sound field. With `Moving Speakers` on, small blue cubes show where the extra virtual speakers are.

Badges: **Clip** (click to clear), **High Load** (audio blocks ran late), **Limiting** (the limiter is reducing peaks).

## 8. Atmos with BlackHole

1. Install BlackHole 16ch and reboot.
2. Choose **Source** → **Atmos 7.1.4**. AudioStage configures BlackHole and switches the system output to it while running; your keyboard volume keys still control your DAC. No microphone permission is needed.
3. In Apple Music, set `Settings ▸ Playback ▸ Dolby Atmos` to **Automatic**. With **Always On**, Music may mix down to stereo first.

AirPlay works with stereo sources only, not with Atmos 7.1.4.

Stereo and multichannel tracks switch automatically. AudioStage tries 96, 48, then 44.1 kHz; if your DAC accepts none, click **Use Stereo**.

## 9. Rooms

Download `AudioStage-BRIR-Presets-v3.12.0.zip` from the [v3.12.0 release](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0) (the rooms have not changed since), open `Settings` → `Open Rooms Folder` (`~/Library/Application Support/AudioStage/BRIRs/`) and copy the files in. Keep the `Virtual` subfolder as it is. If you have the v3.11 pack, replace its `Virtual` rooms: `Studio - Ideal` and `Cinema - Ideal` are new versions, and `Reference - Ideal` is new.

| Room | Character |
| :--- | :--- |
| `Studio - Ideal · 7.1.4` | Virtual, for pop and vocals: speakers close, clear, least room |
| `Reference - Ideal · 7.1.4` | Virtual, for everyday listening: balanced |
| `Cinema - Ideal · 7.1.4` | Virtual, for films and soundtracks: the most open, dialogue stays clear |
| `Reference - Dry · 7.1.4` | Dry, no room tail |
| `Studio - Calypso · 7.1` | Tight studio, good everyday stereo |
| `Studio - BBC · 7.1.4` | Control room, Atmos music and vocals |
| `Studio - WDR · 7.1` | Airier broadcast studio |
| `Studio - Salford · 7.1` | The most open of the studios |
| `Cinema - ASH Focus · 7.1.4` | Focused cinema, clear dialogue |
| `Cinema - ASH Hall · 7.1.4` | More enveloping theater |
| `Cinema - ASH Wide · 7.1.4` | Wide, large-scale cinema |
| `Hall - WDR · 7.1` | Concert hall |

The **Virtual** rooms are computed from SADIE-II KU100 dummy head data (Apache 2.0). They also use loudspeaker measurements from Aalto Acoustics Lab (CC BY 4.0).

**Import Room…** accepts WAV, AIFF or CAF impulse responses with 4, 7, 14 (HeSuVi) or 22 (7.1.4) channels, and files them under **Personal**.

## 10. When Something Goes Wrong

AudioStage retries once by itself where that is safe. If it still fails, the panel shows one reason and at most one button.

| Panel says | Button |
| :--- | :--- |
| Plugin stopped or did not load | **Reload Plugin** |
| Plugin not installed, or its settings unreadable | **Use No Plugin** |
| Room did not load | **Choose Room** |
| Settings were not saved | **Try Again** |
| Sample rate not supported (Atmos) | **Use Stereo** |
| Atmos can't play over AirPlay | **Use Stereo** |
| Audio capture is not allowed | **Open Privacy Settings** |
| Other start or preset failures | **Reconnect** |

When the sound is muted because the plugin is missing or stopped, switching to Bypass lets you hear the original.

**Surround 4.0, Surround 6.0 or Wide Envelopment is gone**: `Surround 7.1.4` replaces them since v3.12. Old settings and presets switch to it by themselves, with the `Focused` sound.

**Old settings act up after a major update**: just reset them. Quit AudioStage, run `defaults delete io.github.formlesselephant.AudioStage` in Terminal, and set it up again. Saved presets and room files stay.

**DAC disconnected**: the whole Mac goes silent rather than playing through the speakers. Reconnect the DAC and it resumes, or click **Play on …** to use another output.

**Processing stopped after several tries**: if the audio stream keeps failing on the same output, AudioStage stops retrying instead of switching outputs back and forth. Click **Reconnect**, or choose another output.

**Atmos has no sound or only two channels**: check that BlackHole is installed and you rebooted, set Dolby Atmos to Automatic, and check the audio recording permission.

## More

- [Headphone EQ AI Prompt Guide](HEADPHONE_EQ_AI_PROMPT_GUIDE.md)
- [Headphone A/B Matcher Guide](HEADPHONE_AB_MATCHER_GUIDE.md)
- [Documentation Hub](../README.md)
