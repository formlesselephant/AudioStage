# AudioStage v3.12.0

Stereo music can now surround you. **Requires Apple Silicon and macOS 27.0 or later.** On macOS 15 to 26, stay on v3.8.0.

## What's new since v3.11.1

- **Surround 7.1.4 for stereo**: spreads any stereo music over 11 virtual speakers, overhead included. Choose `Focused` for firm vocals or `Spacious` for a larger space. Open the Stage options and set **Layout** to `Surround 7.1.4`.
- **Three virtual rooms**: `Studio - Ideal` and `Cinema - Ideal` are new versions, and `Reference - Ideal` joins them for everyday listening. They are now the same room with the speakers at three distances.
- **Atmos bass**: the LFE channel was too quiet. It now plays at its standard level, set for each room.
- **Built-in room**: now about as loud as the other rooms.
- **Signal Monitor**: calmer level bars. It and the plugin window return to their last place after a restart, also when they were tiled.
- **Safer restarts**: if the audio stream keeps failing, AudioStage stops retrying instead of switching outputs back and forth.

## Before you update

- **Get the new room pack**: the `Virtual` rooms changed. Download `AudioStage-BRIR-Presets-v3.12.0.zip`, open `Settings` → `Open Rooms Folder`, and replace the files.
- `Surround 4.0`, `Surround 6.0` and `Wide Envelopment` are gone. Settings and presets that used them switch to `Surround 7.1.4` with the `Focused` sound.
- **Going back to an older version**: v3.11.1 and earlier can't read the new settings. Before updating, choose **Export Presets…** and run `defaults export io.github.formlesselephant.AudioStage ~/Desktop/AudioStage-settings.plist` in Terminal. To go back, quit AudioStage, install the older app, and run the same command with `import` instead of `export`.
- `Surround 7.1.4` needs a room with surround speakers, so it isn't available with **Built-in**. It adds about 9 ms of delay.

## Good to know

- Atmos 7.1.4 needs [BlackHole 16ch](https://existential.audio/blackhole/) and doesn't work over AirPlay. Stereo does, including `Surround 7.1.4`.
- The app is ad-hoc signed and not notarized. After moving it to Applications, run `xattr -dr com.apple.quarantine /Applications/AudioStage.app` once.
- Room files have their own licenses. Seven of the twelve are for non-commercial use only; see `ROOM_LICENSES.txt`.
- The stereo upmix is based on [UpmixRT](https://github.com/sweetspotsoundsystem/upmix-rt) by Axel Delafosse, MIT License.

## 中文

立体声音乐现在也能环绕四周和头顶。**需要 Apple Silicon 和 macOS 27.0 或更高。** macOS 15 至 26 请继续用 v3.8.0。

- **立体声 Surround 7.1.4**：把任何立体声音乐铺到 11 只虚拟音箱，包括头顶。`Focused` 人声更实，`Spacious` 空间更大。展开 Stage 选项，把 **Layout** 设为 `Surround 7.1.4` 即可。
- **三间虚拟房间**：`Studio - Ideal` 和 `Cinema - Ideal` 换成新版，新增适合日常听的 `Reference - Ideal`。三间是同一个房间，只差音箱距离。
- **Atmos 低音**：以前 LFE 声道偏小，现在按标准电平播放，并按房间分别校准。
- **Built-in 房间**：响度与其他房间接近。
- **Signal Monitor**：音量条更平稳。它和插件窗口重启后会回到上次的位置，吸附过屏幕边缘也一样。
- **重启更稳妥**：音频流反复出错时会停止重试，不再来回切换设备。

**更新前请注意**

- **请下载新的房间包**：`Virtual` 房间有变化。下载 `AudioStage-BRIR-Presets-v3.12.0.zip`，打开 `Settings` → `Open Rooms Folder` 替换文件。
- `Surround 4.0`、`Surround 6.0` 和 `Wide Envelopment` 已移除。用过它们的设置和预设会自动换成 `Surround 7.1.4`，声音为 `Focused`。
- **想退回旧版**：v3.11.1 及更早版本读不出新设置。更新前请先 **Export Presets…**，并在终端执行上面的 `defaults export` 命令备份设置。退回时先退出 AudioStage，装好旧版，再把命令里的 `export` 换成 `import` 执行一次。
- `Surround 7.1.4` 需要有环绕音箱的房间，**Built-in** 不能用；会增加约 9 毫秒延迟。
- Atmos 仍需 BlackHole 16ch，不能用 AirPlay；立体声可以，包括 `Surround 7.1.4`。应用未公证，首次打开前要执行一次上面的 `xattr` 命令。12 个房间中有 7 个仅限非商用。
