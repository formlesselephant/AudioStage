# AudioStage v3.12.1

Sounds between two speakers can now be sharper in the Ideal rooms. **Requires Apple Silicon and macOS 27.0 or later.** On macOS 15 to 26, stay on v3.8.0.

## What's new since v3.12.0

- **Moving Speakers** (optional, off by default): a sound between two speakers normally comes from both of them and can turn vague, most of all overhead. This gives it a virtual speaker of its own, in the direction it comes from, that moves along with it. It works with Atmos and other multichannel sources, and with stereo in `Surround 7.1.4`.
- **Signal Monitor**: small blue cubes show where the moving speakers are.

To try it, pick `Studio - Ideal`, `Reference - Ideal` or `Cinema - Ideal`, open the Stage options and tick `Moving Speakers`.

## Good to know

- It adds just under 30 ms of delay while it is on, and more CPU load.
- With `Surround 7.1.4`, stereo mixes that are already very wide may sound wider still.
- **The room pack has not changed.** If you have the v3.12.0 rooms, there is nothing to replace. Otherwise, get `AudioStage-BRIR-Presets-v3.12.0.zip` from the [v3.12.0 release](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0).
- Updating from v3.11.1 or earlier? Please read "Before you update" in the [v3.12.0 notes](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0) first.
- Atmos 7.1.4 needs [BlackHole 16ch](https://existential.audio/blackhole/) and doesn't work over AirPlay.
- The app is ad-hoc signed and not notarized. After moving it to Applications, run `xattr -dr com.apple.quarantine /Applications/AudioStage.app` once.
- Moving Speakers uses data from the [SADIE II Database](https://zenodo.org/records/12092466), University of York, Apache 2.0.

## 中文

在 Ideal 房间里，两只音箱之间的声音现在可以更清晰。**需要 Apple Silicon 和 macOS 27.0 或更高。** macOS 15 至 26 请继续用 v3.8.0。

- **Moving Speakers**（可选，默认关闭）：两只音箱之间的声音平时由它们一起发出，容易发虚，头顶尤其明显。打开后，会在声音的方向上放一只虚拟音箱，跟着声音移动。Atmos 等多声道来源，以及立体声的 `Surround 7.1.4` 都能用。
- **Signal Monitor**：蓝色小方块表示移动音箱的位置。

使用方法：选 `Studio - Ideal`、`Reference - Ideal` 或 `Cinema - Ideal`，展开 Stage 选项，勾选 `Moving Speakers`。

**请注意**

- 打开后会增加不到 30 毫秒延迟，CPU 占用也会增加。
- 用 `Surround 7.1.4` 时，左右本来就分得很开的立体声可能会显得更宽。
- **房间包没有变化。** 已有 v3.12.0 房间的不用替换；没有的请到 [v3.12.0 发布页](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0)下载 `AudioStage-BRIR-Presets-v3.12.0.zip`。
- 从 v3.11.1 或更早版本更新，请先看 [v3.12.0 说明](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0)里的“更新前请注意”。
- Atmos 仍需 BlackHole 16ch，不能用 AirPlay。应用未公证，首次打开前要执行一次上面的 `xattr` 命令。
