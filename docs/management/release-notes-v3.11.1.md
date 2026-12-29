# AudioStage v3.11.1

A fix for the equalizer window. **Requires Apple Silicon and macOS 27.0 or later.**

- **Fixed**: resizing `ZL Equalizer 2` left grey strips or cut off part of it.
- **New**: its window now resizes from any edge or corner, like other Mac windows. The plugin redraws when you let go.
- The plugin's own corner handle is turned off, and the smallest size is 600 × 345.
- Panels open inside the plugin may close after a resize. Your EQ settings are kept.
- Other plugins still choose their own size, and the window follows.

## Good to know

- The rooms haven't changed. If you need them, use `AudioStage-BRIR-Presets-v3.11.0.zip` from [v3.11.0](https://github.com/formlesselephant/AudioStage/releases/tag/v3.11.0), which also lists what's new in 3.11.
- The app is ad-hoc signed and not notarized. After moving it to Applications, run `xattr -dr com.apple.quarantine /Applications/AudioStage.app` once.

## 中文

修复均衡器窗口。**需要 Apple Silicon 和 macOS 27.0 或更高。**

- **修复**：调整 `ZL Equalizer 2` 窗口大小时出现灰边或内容被裁。
- **改进**：窗口四边四角都能拖，和其他 Mac 窗口一样。松手后插件按新大小重画。
- 插件自带的右下角拖角已停用，最小尺寸为 600 × 345。
- 调整大小后，插件里打开的面板可能会关闭，EQ 参数不受影响。
- 其他插件仍自己决定大小，窗口跟随。

**注意**：房间没有变化，需要时请到 [v3.11.0](https://github.com/formlesselephant/AudioStage/releases/tag/v3.11.0) 下载 `AudioStage-BRIR-Presets-v3.11.0.zip`。应用未公证，首次打开前要执行一次上面的 `xattr` 命令。
