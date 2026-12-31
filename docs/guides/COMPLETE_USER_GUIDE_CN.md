# AudioStage 使用教程

[English](COMPLETE_USER_GUIDE.md) | 简体中文 | [文档总导航](../README.md)

本文描述 `v3.12.1`，需要 Apple Silicon、macOS 27.0 或更高。macOS 15 至 26 请用旧版 `v3.8.0`，菜单与本文不同。

## 1. 工作方式

AudioStage 捕获 Mac 的声音，放进一个房间，经过一个 Audio Unit 插件，再送到 DAC 或耳机。

```mermaid
flowchart LR
    ST["立体声捕获"] -->|"Nearfield"| RM["房间"]
    ST -->|"Surround 7.1.4"| UP["上混到 11 只音箱"]
    UP --> RM
    ST -->|"Off"| AU["Audio Unit 插件"]
    AT["经 BlackHole 的 Atmos 7.1.4"] --> RM
    RM --> AU
    AU --> OG["Output Gain"]
    OG --> LIM["峰值限制器"]
    LIM --> OUT["DAC 或耳机"]
```

房间负责空间感，耳机校准交给插件。换耳机只需换 EQ，房间不用动。

### Surround 7.1.4 怎么工作

立体声音乐只有两个声道。`Surround 7.1.4` 把声音分成八个频段，估计每个声音的位置和扩散程度，再铺到 11 只虚拟音箱：前方三只、侧后四只、头顶四只。

```mermaid
flowchart LR
    IN["立体声音乐"] --> AN["分 8 个频段分析"]
    AN --> SF["带方向和高度的声场"]
    SF --> SP["11 只虚拟音箱"]
    SP --> SO["Focused 或 Spacious 声音"]
    SO --> RM["房间"]
```

- 人声等居中的声音主要留在前方，环境声移到四周和头顶。
- 任何立体声来源都能实时处理，不用预先分析整首歌，增加约 9 毫秒延迟。
- 它是从两个声道推算出来的，不能代替真正的 Atmos 混音。用 Atmos 来源播放的 Atmos 曲目仍走自己的声道。

## 2. 安装

### 下载

**国内离线完整包**（含应用、12 个房间、`ZL Equalizer 2` AU、离线文档和一键安装脚本。不含 `BlackHole 16ch`：需要 Atmos 7.1.4 请从[官网](https://existential.audio/blackhole/)下载安装，安装脚本会给出并可打开这个页面）：
1. 前往 **[蓝奏云免登下载](https://wwbwb.lanzouc.com/b01jtn2uwd)**（提取码：**`hp5c`**）下载 `AudioStage-v3.12.1-Offline-arm64.zip`。
2. 解压后右键打开 **`安装 AudioStage.command`**（或在终端输入 `bash ` 后拖入回车），按提示完成安装。

**GitHub**：
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.12.1-arm64.zip`，解压后将 `AudioStage.app` 拖入 `/Applications/`。
2. 首次打开前在终端执行一次解除隔离命令（ad-hoc 签名，未公证）：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
3. 从 `/Applications/` 或 Spotlight 启动 **AudioStage**。

### 从源码构建

需要 Apple Silicon 和 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

### 可选依赖

需要 Atmos 或耳机 EQ 时运行：

```bash
./Scripts/install-deps.sh
```

它会安装 `BlackHole 16ch`（通过 Homebrew）和 `ZL Equalizer 2` 的 AU 版。装完 BlackHole 请重启。

## 3. 首次使用

1. 接好耳机或 DAC，点菜单栏图标。
2. 点 **Enable on This Device**。没启用的输出设备保持系统原声。
3. macOS 询问时允许录制系统音频。错过了就点面板里的 **Open Privacy Settings**。

接管音量开得很高的设备时，AudioStage 会把它降到约三分之二。没有软件音量的 DAC 保持自身电平。

## 4. 控制面板

点菜单栏图标打开。面板会保持打开，方便连续调整。顶部是输出设备、状态和总开关，关掉开关就是 Bypass。

### Source

- **All System Audio**，可勾选 **Exclude Calls**，不处理通话和会议软件。
- 从列表里选一个或多个应用。
- **Atmos 7.1.4**，装了 BlackHole 16ch 才会出现（见第 8 节）。

### Headphones（预设）

预设保存插件及其参数，以及 Stage 设置（房间、尾长、布局、声音、Center Focus）。增益跟着输出设备走，不进预设。

- **Save as New Preset…** 新建；点列表里的名字切换。
- 有改动时，名字旁出现 **Save**。带着未保存的改动切换会先询问。
- **Save Changes**、**Rename…**、**Delete…** 针对当前预设；删除的预设进废纸篓。
- **Export Presets…** 把全部预设导出为一个文件；**Import Presets…** 在本机或另一台 Mac 导入。房间文件和插件不随文件带走，缺什么会提示。

### Plugin

选 **None** 或已安装的 Audio Unit 效果器。**Open**（`⌘E`）打开插件窗口，可置顶。插件参数按输出设备分别记忆。

用 `ZL Equalizer 2` 做耳机 EQ 时：使用最小相位，关闭动态 EQ 和自动增益，前级要给提升量留出余量。

### Stage

直接选房间：**Built-in**、**Virtual**、**Rooms** 或 **Personal**。右侧箭头展开更多选项：

- **Mode**（仅 Atmos 来源）：`Stereo` 或 `Atmos`，两套房间分别设置。
- **Tail**：`Min`、`Short`、`Medium`、`Long`、`Full`。
- **Layout**（立体声）：`Off` 关掉房间但保留插件；`Nearfield` 用前方两只音箱播放；`Surround 7.1.4` 把音乐铺到房间的所有音箱。布局为 `Off` 时选房间，会打开 `Nearfield`。
- **Sound**（选了 `Surround 7.1.4` 才出现）：`Focused` 人声和前方更实；`Spacious` 声场更大，前方较松。
- **Moving Speakers**（三间 `Ideal` 房间，来源为 Atmos 或布局为 `Surround 7.1.4` 时出现）：默认关闭。两只音箱之间的声音平时由它们一起发出，听起来容易发虚。打开后，会在声音的方向上放一只虚拟音箱，跟着声音移动。它会增加不到 30 毫秒延迟；左右分得很开的立体声可能会显得更宽。
- **Center Focus**（用于 `Nearfield`）：让人声更稳地居中，需要房间带中置声道。

`Surround 7.1.4` 需要有环绕音箱的房间，所以 **Built-in** 不能用。你的选择会保留：换到支持的房间之前，先按 `Nearfield` 播放。7.1 房间没有头顶音箱，头顶的声音会并入其他音箱。

### Output Gain 与 Atmos Gain

- **Output Gain**（−12 到 +12 dB）作用在插件之后。
- **Match** 听几秒，把 Output Gain 调到处理后与 Bypass 响度接近。匹配时要有音乐在播。
- **Atmos Gain**（−6 到 +10 dB）只在 Atmos 来源时出现，用来提升偏小声的多声道内容。
- 数值旁的箭头图标可归零。

限制器会压住峰值，避免削波。

### Monitor、Settings、Quit

见第 6、7 节。**Quit** 后 Mac 恢复原声。

## 5. Bypass 与快捷键

**右键** 或 **Option + 点击** 菜单栏图标切换 Bypass。

| 按键 | 动作 |
| :--- | :--- |
| `⌘B` | Bypass |
| `⌘E` | 打开插件窗口 |
| `⌘M` | Signal Monitor |
| `⌘R` | Reconnect |
| `⌘,` | Settings |
| `⌘Q` | Quit |
| `Esc` | 关闭面板或设置窗口 |

快捷键在 AudioStage 窗口拥有键盘焦点时有效；`⌘R` 和 `⌘,` 需在面板里。其他窗口用 `⌘W` 关闭。

状态圆点：**绿** 立体声、**青** Atmos、**橙** Bypass、**蓝** 待机、**灰** 直通或等待、**红** 有问题。

## 6. Settings

| 选项 | 作用 |
| :--- | :--- |
| `Use AudioStage on …` | 启用或停用当前输出 |
| `Reconnect` | 重新启动处理 |
| `Match sample rate to the track` | 跟随 Apple Music 的采样率（Atmos 下不可用） |
| `Stand by when nothing plays` | 静音一段时间后释放音频，播放时恢复 |
| `Lower Output Gain when it clips` | 正增益持续触发限制器时自动回调 |
| `Match room loudness` | 让各房间响度接近 |
| `Import Room…`、`Open Rooms Folder` | 管理房间文件 |
| `Atmos in stereo` | 立体声来源下播放 Apple Music Atmos 曲目时：`Plugin Only`、`Full Passthrough` 或 `Full Processing` |
| `Launch at login` | 开机启动（应用需放在“应用程序”里） |

## 7. Signal Monitor

可缩放的声场窗口。标题显示模式和房间，或没有声音的原因。指针移上去可看扬声器名称、处理链路、采样率、延迟、负载和峰值。标题栏按钮可置顶、切换房间视图与俯视图、隐藏声场。打开 `Moving Speakers` 后，蓝色小方块表示增加的虚拟音箱所在的位置。

角标：**Clip**（点击清除）、**High Load**（音频块处理超时）、**Limiting**（限制器正在压峰值）。

## 8. 用 BlackHole 听 Atmos

1. 安装 BlackHole 16ch 并重启。
2. 选 **Source** → **Atmos 7.1.4**。AudioStage 会自动配置 BlackHole，运行时把系统输出切到它；键盘音量键仍控制你的 DAC。不需要麦克风权限。
3. 在 Apple Music 的 `设置 ▸ 播放 ▸ 杜比全景声` 选 **自动**。选“始终打开”时，Music 可能先混成立体声。

AirPlay 只能用于立体声来源，Atmos 7.1.4 不行。

立体声和多声道曲目自动切换。AudioStage 依次尝试 96、48、44.1 kHz；DAC 都不支持时点 **Use Stereo**。

## 9. 房间

从 [v3.12.0 发布页](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0) 下载 `AudioStage-BRIR-Presets-v3.12.0.zip`（之后房间没有变化），打开 `Settings` → `Open Rooms Folder`（`~/Library/Application Support/AudioStage/BRIRs/`），把文件拷进去，`Virtual` 子目录原样保留。用过 v3.11 房间包的，请替换 `Virtual` 里的房间：`Studio - Ideal` 和 `Cinema - Ideal` 是新版，`Reference - Ideal` 是新增的。

| 房间 | 特点 |
| :--- | :--- |
| `Studio - Ideal · 7.1.4` | 虚拟房间，流行歌和人声：音箱近，清楚，房间感最少 |
| `Reference - Ideal · 7.1.4` | 虚拟房间，日常聆听：最均衡 |
| `Cinema - Ideal · 7.1.4` | 虚拟房间，电影和原声：最开阔，对白依然清楚 |
| `Reference - Dry · 7.1.4` | 干声，没有房间尾音 |
| `Studio - Calypso · 7.1` | 紧凑录音室，日常听立体声 |
| `Studio - BBC · 7.1.4` | 控制室，适合 Atmos 音乐和人声 |
| `Studio - WDR · 7.1` | 稍通透的广播录音室 |
| `Studio - Salford · 7.1` | 录音室里最开阔的一个 |
| `Cinema - ASH Focus · 7.1.4` | 聚焦型影院，对白清晰 |
| `Cinema - ASH Hall · 7.1.4` | 包围感更强的影厅 |
| `Cinema - ASH Wide · 7.1.4` | 宽大的影院 |
| `Hall - WDR · 7.1` | 音乐厅 |

**Virtual** 房间由 SADIE-II KU100 人工头数据（Apache 2.0）计算生成。同时使用了 Aalto Acoustics Lab 的音箱实测数据（CC BY 4.0）。

**Import Room…** 支持 4、7、14（HeSuVi）或 22（7.1.4）声道的 WAV、AIFF、CAF 脉冲响应，导入后归在 **Personal**。

## 10. 出问题时

能安全自动恢复的，AudioStage 会先自己试一次。仍不行时，面板显示一个原因和最多一个按钮。

| 面板提示 | 按钮 |
| :--- | :--- |
| 插件停止或没载入 | **Reload Plugin** |
| 插件未安装，或插件设置读不出 | **Use No Plugin** |
| 房间没载入 | **Choose Room** |
| 设置没存上 | **Try Again** |
| 采样率不支持（Atmos） | **Use Stereo** |
| Atmos can't play over AirPlay | **Use Stereo** |
| 没有录音权限 | **Open Privacy Settings** |
| 其他启动或预设失败 | **Reconnect** |

插件缺失或停止导致静音时，切到 Bypass 可以听原声。

**找不到 Surround 4.0、Surround 6.0 或 Wide Envelopment**：v3.12 起由 `Surround 7.1.4` 取代。旧设置和旧预设会自动换过去，声音为 `Focused`。

**大版本更新后旧设置不对劲**：直接重置。退出 AudioStage，在终端运行 `defaults delete io.github.formlesselephant.AudioStage`，再重新设置。已存的预设和房间文件会保留。

**DAC 断开**：整机静音，不会改从扬声器播放。接回 DAC 自动恢复，或点 **Play on …** 改用别的输出。

**试了几次后停止处理**：同一输出设备的音频流反复出错时，AudioStage 会停止重试，不再来回切换设备。点 **Reconnect**，或换一个输出设备。

**Atmos 没声音或只有两个声道**：确认已装 BlackHole 并重启过，杜比全景声设为“自动”，并检查录音权限。

## 更多

- [耳机校准 EQ AI 制作指南](HEADPHONE_EQ_AI_PROMPT_GUIDE.md)
- [Headphone A/B Matcher 使用指南](HEADPHONE_AB_MATCHER_GUIDE.md)
- [文档总导航](../README.md)
