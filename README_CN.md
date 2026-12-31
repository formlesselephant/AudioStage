# AudioStage

[English](README.md) | 简体中文 | [全流程使用教程](docs/guides/COMPLETE_USER_GUIDE_CN.md) | [文档总导航](docs/README.md)

面向 Apple Silicon 的极简原生 macOS 菜单栏空间音频引擎、MIMO BRIR 房间卷积器与 Audio Unit 宿主，支持**全系统音频**、**Apple Music** 与**原生 12 声道 Dolby Atmos 7.1.4**。

100% 基于 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`Accelerate`、`CoreAudioKit`、`AppKit`、`ServiceManagement`）构建，不需要安装第三方组件。立体声上混基于开源的 [UpmixRT](https://github.com/sweetspotsoundsystem/upmix-rt)，代码已包含在内。

## 功能（`v3.12.1`）

- **Source**：捕获全系统或指定应用（无需虚拟驱动），或经 BlackHole 16ch 使用 `Atmos 7.1.4`。
- **Headphones**：把插件、插件参数和房间设置存成预设，可切换、导入、导出。
- **Stage**：选房间（内置、三间虚拟房间、BRIR 房间包或自己导入），可调尾长、布局和 `Center Focus`。Ideal 房间可开启 `Moving Speakers`，让 Atmos 多声道和 Surround 7.1.4 上混的声音定位在音箱之间。
- **立体声 Surround 7.1.4**：把任何立体声音乐铺到 11 只虚拟音箱，包括头顶，有 `Focused` 和 `Spacious` 两种声音。
- **Plugin**：一个 Audio Unit 插槽，用于耳机 EQ 或其他效果。
- **增益**：`Output Gain`（带 `Match` 响度匹配）、独立的 `Atmos Gain`、峰值限制器。
- **Signal Monitor**：实时查看声场、电平和负载。
- **AirPlay**：立体声来源可用，`Atmos 7.1.4` 不行。
- **安全**：新输出设备启用前保持原声；DAC 断开时整机静音，不会突然从扬声器放出来。

## 音频处理链路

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

房间负责空间，插件负责耳机校准。`Surround 7.1.4` 先把直接声和环境声分开，摆到四周和头顶，再送进房间。

## 运行环境

- **Apple Silicon Mac（`arm64`）**
- **macOS 27.0 或更高**（macOS 15 至 26 请用旧版 `v3.8.0`）
- **可选**：[BlackHole 16ch](https://existential.audio/blackhole/)（用于 `Atmos 7.1.4`）、Audio Unit EQ 插件（如 **ZL Equalizer 2**）
- **从源码构建**：仅需 Xcode Command Line Tools（`xcode-select --install`）

## 快速开始

完整说明见 **[全流程使用教程](docs/guides/COMPLETE_USER_GUIDE_CN.md)**。

### 一、安装 AudioStage

#### 方式 1：国内高速离线完整包（免 GitHub / 零联网一键安装，推荐）
内含已签名的 `AudioStage.app`、12 个房间、`ZL Equalizer 2` AU 插件、离线文档和一键安装脚本。不含 `BlackHole 16ch`：需要 `Atmos 7.1.4` 请从[官网](https://existential.audio/blackhole/)下载安装（安装脚本会给出并可打开这个页面）。
1. 前往 **[蓝奏云免登下载](https://wwbwb.lanzouc.com/b01jtn2uwd)**（提取码：**`hp5c`**）下载 `AudioStage-v3.12.1-Offline-arm64.zip`。
2. 解压后右键打开 **`安装 AudioStage.command`**（或在终端输入 `bash ` 后将其拖入回车），按提示 30 秒完成全部安装并自动启动。

#### 方式 2：从 GitHub Releases 下载单应用包
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.12.1-arm64.zip`。
2. 解压后将 `AudioStage.app` 拖入 `/Applications/`。
3. 首次打开前在终端执行一次解除自签名隔离命令：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. 在 `/Applications` 或 Spotlight 中启动 **AudioStage**。

#### 方式 3：从源码构建
```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

### 二、一键安装可选依赖（`BlackHole 16ch` + `ZL Equalizer 2`）

仅使用立体声捕获且无需后置 EQ 时可跳过本节。否则运行一键脚本（安装 `BlackHole 16ch` 后请**重启一次 Mac**）：

```bash
./Scripts/install-deps.sh
```

然后在面板选择 `Source` → `Atmos 7.1.4`。在 **Apple Music** 中打开 `音乐 ▸ 设置 ▸ 播放`，将 **杜比全景声** 设为 **自动**。设为“始终打开”时，Music 可能在 AudioStage 收到之前就把 Atmos 混成双声道。

### 三、添加房间（可选）

从 [v3.12.0 发布页](https://github.com/formlesselephant/AudioStage/releases/tag/v3.12.0) 下载 `AudioStage-BRIR-Presets-v3.12.0.zip`（之后房间没有变化）。打开 `Settings` → `Open Rooms Folder`，把文件放进去，`Virtual` 子目录原样保留。自己的文件用 `Import Room…` 导入。房间包里的 12 个房间见[使用教程](docs/guides/COMPLETE_USER_GUIDE_CN.md)。用过 v3.11 房间包的，请替换 `Virtual` 里的房间，它们是新版。

### 四、首次使用与日常操作

1. 点菜单栏图标 → **Enable on This Device**，并允许录制系统音频。
2. 选好 **Source**、**Plugin** 和 **Stage** 房间，在 **Headphones** 里 **Save as New Preset…**。

- **右键** 或 **Option + 点击** 菜单栏图标：切换 **Bypass**。
- 面板打开时：`⌘B` Bypass、`⌘E` 插件窗口、`⌘M` Signal Monitor、`⌘R` Reconnect、`⌘,` Settings、`⌘Q` Quit。

## 完整文档

- **[全流程使用与调校教程 (中文)](docs/guides/COMPLETE_USER_GUIDE_CN.md)** | **[Complete User Guide (EN)](docs/guides/COMPLETE_USER_GUIDE.md)**
- **[文档总导航 (`docs/`)](docs/README.md)** — 收录耳机校准 EQ AI 制作指南、`HeadphoneABMatcher` 使用指南、声学校准与 BRIR 标准、单盲听测报告与项目开发手册。

## 开源协议

应用代码基于 [MIT License](LICENSE) 开源，其中包含同为 MIT 的 UpmixRT 代码（[许可](Resources/licenses/UpmixRT.txt)）。房间文件各有自己的许可，见房间包内的 `ROOM_LICENSES.txt`（仓库 `Resources/licenses/ROOM_LICENSES.txt`）。其中七间源自 ASH-Listening-Set，仅限非商用。
