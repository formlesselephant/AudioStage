# AudioStage v3.11.0

**Requires Apple Silicon and macOS 27.0 or later.** On macOS 15 to 26, stay on v3.8.0.

## What's new since v3.8.0

- **New panel**: source, headphones, room, plugin and gain in one place, built with system controls.
- **Headphone presets**: save the plugin, its settings and the room together. Switch, import and export them.
- **Two virtual rooms**: `Studio - Ideal` for music and `Cinema - Ideal` for films, computed rather than recorded.
- **Hall - WDR**: a new version with less reverb.
- **Signal Monitor**: a redrawn 3D view of the sound field.
- **Safer outputs**: a new output stays untouched until you enable it, and a disconnected DAC mutes the Mac instead of jumping to the speakers.
- **Clearer problems**: each one shows a short message and one matching action.

## Good to know

- Atmos 7.1.4 doesn't work over AirPlay. Stereo does.
- Atmos needs [BlackHole 16ch](https://existential.audio/blackhole/), which is no longer in the offline bundle. Install it from the official site.
- The app is ad-hoc signed and not notarized. After moving it to Applications, run `xattr -dr com.apple.quarantine /Applications/AudioStage.app` once.
- Room files have their own licenses. Seven of the eleven are for non-commercial use only; see `ROOM_LICENSES.txt`.

## 中文

**需要 Apple Silicon 和 macOS 27.0 或更高。** macOS 15 至 26 请继续用 v3.8.0。

- **新面板**：来源、耳机、房间、插件和增益集中在一处，使用系统控件。
- **耳机预设**：插件、插件参数和房间一起保存，可切换、导入和导出。
- **两间虚拟房间**：`Studio - Ideal` 听音乐，`Cinema - Ideal` 看电影，由计算生成，不是实录。
- **Hall - WDR**：换成混响更少的新版。
- **Signal Monitor**：重画的立体声场视图。
- **输出更安全**：新设备启用前不会被改动；DAC 断开时 Mac 会静音，不会突然外放。
- **提示更清楚**：每种问题只给一句说明和一个对应操作。

**注意**：Atmos 7.1.4 不能用 AirPlay，立体声可以。离线包不再附带 BlackHole，需要 Atmos 请到官网安装。应用未公证，首次打开前要执行一次上面的 `xattr` 命令。11 个房间中有 7 个仅限非商用。
