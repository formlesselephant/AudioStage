# AudioStage

[English](README.md) | 简体中文 | [全流程使用教程](docs/guides/COMPLETE_USER_GUIDE_CN.md) | [文档总导航](docs/README.md)

面向 Apple Silicon 的极简原生 macOS 菜单栏空间音频引擎、MIMO BRIR 房间卷积器与 Audio Unit 宿主，支持**全系统音频**、**Apple Music** 与**原生 12 声道 Dolby Atmos 7.1.4**。

100% 基于 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`Accelerate`、`CoreAudioKit`、`AppKit`、`ServiceManagement`）构建，零第三方依赖。

## 核心特性（`v3.7.0`）

- **双模式音频源路由（`Source ▸`）**：
  - **立体声捕获（`All System Audio` / `Selected Apps`）**：基于原生 Core Audio Process Tap 零驱动拦截全系统或指定应用音频，支持 `Exclude Calls` 自动排除通话/会议软件。
  - **原生多声道（`Atmos 7.1.4`）**：通过指向 `BlackHole 16ch` 的 16 声道 Core Audio Process Tap 接收真正的 12 声道离散音频（`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`），**无需麦克风权限、菜单栏零橙色麦克风指示灯**。内置实时立体声/多声道自动识别（`0 ms` 瞬时触发、`1.5 s` AutoMix 尾音保持、`40 ms` S-Curve 交叉淡化），Apple Music 混播立体声与杜比全景声歌单时全程无感自动切换。
- **原生零延迟 MIMO BRIR 卷积引擎（`Stage ▸`）**：
  - 基于 Apple Accelerate `vDSP_DFT_zrop` 实现均匀分块重叠保留（UPOLS）实时卷积。
  - 支持 `4ch`（2.0）、`7ch / 14ch`（HeSuVi 7.1）、`22ch`（Atmos 7.1.4）的 `.wav / .aiff / .caf` BRIR 文件，高精度 `AVAudioConverter` 重采样、自动对齐前置直达声与 LFE 峰值延迟，并在 `BRIR Auto Level` 内置 `-3.5 dB` 瞬态防削波余量。
  - **三分区 `Engine` 菜单**：清晰划分为 **`Built-in`**（内置零依赖引擎）、**`BRIR Presets`**（9 套通过 8 项客观指标验收、按空间开阔度递增排序的正式房间预设）与 **`BRIR Personal`**（扫描 `BRIRs/Personal/`，供后续导入个性化 HRTF/BRIR 扩展）。
  - **`Center Focus`（支持中置的 7.1 / 7.1.4 立体声 BRIR 默认开启）**：保持 `< 200 Hz` 低频 100% 锁在前置 `FL / FR`，将 `> 200 Hz` 人声核心等响度（`±0.3 dB`）锚定至 BRIR 真实 `0°` 中置声道，消除传统双音箱 `1–2.5 kHz` 虚拟中置梳状滤波凹陷。
  - **Stereo** 与 **Atmos 7.1.4** 各自拥有独立的 `Engine` 与纯时间尺度 5 档 `Room Tail`（`Min · 32 ms`、`Short · 100 ms`、`Medium · 220 ms`、`Long · 450 ms`、`Full · 1.0 s`）。
- **全链路零爆破声（Click-Free）切换**：
  - 切换 BRIR 房间、调整 `Room Tail` 或开关 `BRIR Auto Level` 时采用 **45 ms 零停机真交叉淡化**（无静音断层、不中断硬件 DAC）。
  - `Built-in` 与 Custom BRIR 互切、切换 AU 插件采用**零停机静音窗原子切换**。
  - 重建聚合设备前强制执行 `35 ms` 淡出 + `30 ms` 纯零 DMA 排空。
- **无损直通音量镜像与护耳机制**：
  - `Atmos 7.1.4` 模式下 Process Tap 在驱动衰减前直接截获原幅 0 dBFS 浮点信号，同时键盘音量键/静音键实时镜像到物理 DAC。
  - **首次接入新设备 `42%` 安全初始音量**：首次接管从未记录过的新物理输出设备时，自动将音量安全初始化为 `42%`，杜绝默认 100% 满音压轰耳。
- **解耦 Audio Unit 插槽（`Plugin ▸`）**：
  - 支持 `None`（零插件开销）或任意已安装的 `aufx` 插件（推荐 **ZL Audio: ZL Equalizer 2** 加载 B&K 5128 最小相位耳机校准预设），按物理设备独立持久化参数状态，支持崩溃自动旁路恢复与可置顶独立窗口（`⌘E`）。
- **增益架构、按设备记忆与实时 `Signal Monitor`（`Settings ▸`）**：
  - **Pre-EQ `Atmos Gain`**（`-6 dB` ~ `+4 dB`，默认 `0 dB`）与 **Post-EQ `Output Gain`**（`-6.0 dB` ~ `+6.0 dB`，`0.0 dB` 无损直通），内置峰值防爆 **`Match Dry Level`**（`-2.0 dBFS` 安全上限）。
  - **实时 `Signal Monitor` 浮窗（`⌘M`）**：可自由缩放（`348×216` 至 `820×460`，关闭时 `0.0%` 空闲开销），展示活跃 DSP 链路、采样率与缓冲延迟、30 Hz VU 阻尼声场监测（**Atmos 7.1.4** 类圆 7 柱 + 内圈 4 光学圆点 + `120 Hz` 滤波后 `LFE` 独立柱；**Stereo** 随 `Layout` 与 `Center Focus` 动态显隐真实虚拟扬声器 `L/R`、`L/C/R`、`Surround 4.0` 与 `Surround 6.0`）、输出双声道峰值表（`1.5 s` Peak-Hold）、`Gain Delta`、`DSP Load` 与防抖 `Clean / Clip` 指示。
  - **按设备独立配置档案 & `Launch at Login`**：为每台已启用输出设备独立记忆 AU 插件状态、Stereo/Atmos 声场、`Atmos Gain` 与 `Output Gain`，支持原生 `SMAppService` 开机自启、`Auto Sample Rate` 与 `Auto Standby`（静音 30 秒后 `0.0% CPU`）。

## 音频处理链路

```mermaid
flowchart LR
    S1["立体声捕获 或 Atmos 7.1.4"] --> R["实时自动 Stereo / Multichannel 路由"]
    R --> E1["Stereo 声场: Layout + Engine + Room Tail"]
    R --> E2["Atmos 7.1.4 声场: Engine + Room Tail + Atmos Gain"]
    E1 --> AU["Audio Unit 插槽: None 或 aufx 插件"]
    E2 --> AU
    AU --> OG["Output Gain: 0 dB 直通或线性微调"]
    OG --> SC["-0.3 dBFS 软限幅保护与 S-Curve 包络"]
    SC --> OUT["物理 DAC / 耳机输出"]
```

## 运行环境

- **Apple Silicon Mac（`arm64`）**
- **macOS 15.0+**（Swift 6 构建）
- **可选依赖**：[BlackHole 16ch](https://existential.audio/blackhole/)（用于 `Atmos 7.1.4`）与 **ZL Equalizer 2**（仅 AU 版，用于 Layer 2 耳机校准）
- **从源码构建**：仅需 Xcode Command Line Tools（`xcode-select --install`），无需完整 Xcode

## 快速开始

完整从 0 到 1 配置、9 套房间听感对比、耳机校准与常见排障，请直接阅读 **[全流程使用与调校教程](docs/guides/COMPLETE_USER_GUIDE_CN.md)**。

### 一、安装 AudioStage

#### 方式 1：直接下载预编译版本（推荐）
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.7.0-arm64.zip`。
2. 解压后将 `AudioStage.app` 拖入 `/Applications/`。
3. 首次打开前在终端执行一次解除自签名隔离命令：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. 在 `/Applications` 或 Spotlight 中启动 **AudioStage**。

#### 方式 2：从源码构建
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

在 **Apple Music** 中打开 `音乐 ▸ 设置 ▸ 播放`，将 **杜比全景声** 设为 **始终打开**（或 **自动**）。AudioStage 会自动将 `BlackHole 16ch` 配置为 16 声道 `Atmos 7.1.4`，无需手动调整“音频 MIDI 设置”。

### 三、导入 9 套正式 BRIR 房间预设（可选）

`v3.7.0` Release 附带 9 套通过 8 项客观指标验收的正式 BRIR 房间预设（`AudioStage-BRIR-Presets-v3.7.0.zip`），按空间开阔度递增排列：

| 排序 | 预设文件 | 格式 / 时长 | 推荐使用场景 |
| :---: | :--- | :---: | :--- |
| 1 | `Reference - Dry.wav` | `22ch / 32 ms` | 极净无混响参考外化声场、鼓点瞬态标杆 |
| 2 | `Studio - Calypso.wav` | `14ch / 500 ms` | 紧致近场录音室，Stereo 流行/人声主力 |
| 3 | `Studio - BBC.wav` | `22ch / 336 ms` | 真 3D 专业审片控制室，Atmos 音乐主力 |
| 4 | `Studio - WDR.wav` | `14ch / 500 ms` | 德国广播控制室，爵士/室内乐/摇滚 |
| 5 | `Studio - Salford.wav` | `14ch / 500 ms` | Studio 组最开阔的听音室，自然现场空间感 |
| 6 | `Cinema - ASH Focus.wav` | `22ch / 500 ms` | 精准聚焦 7.1.4 影院，Atmos 音乐与清晰对白 |
| 7 | `Cinema - ASH Hall.wav` | `22ch / 500 ms` | 厅堂包裹感 7.1.4 影院，沉浸大片观影 |
| 8 | `Cinema - ASH Wide.wav` | `22ch / 500 ms` | 宽银幕 7.1.4 纵深影院，大场面科幻/动作片 |
| 9 | `Hall - WDR.wav` | `14ch / 800 ms` | 真实 800 ms 广播音乐厅，交响乐与古典现场 |

1. 点击菜单栏 **AudioStage** 图标 → `Stage ▸ Open BRIR Folder`（打开 `~/Library/Application Support/AudioStage/BRIRs/`）。
2. 将 9 个 `.wav` 文件放入该目录（个人定制 BRIR 可放入 `BRIRs/Personal/` 或通过菜单 `Import BRIR…` 导入）。

### 四、日常快捷操作

- **`Option + 左键`** 或 **右键** 点击菜单栏图标：一键快速切换 **Bypass** 做 A/B 对比。
- 快捷键：`⌘B` Bypass、`⌘E` 打开插件窗口、`⌘M` 信号监测浮窗、`⌘R` 重新连接、`⌘Q` 退出。
- 状态圆点颜色：**绿色**（立体声运行中）、**青色**（Atmos 活跃）、**橙色**（Bypass 直通对比）、**蓝色**（自动休眠）、**灰色**（直通/等待音频）、**红色**（错误/缺少权限）。

## 完整文档

- **[全流程使用与调校教程 (中文)](docs/guides/COMPLETE_USER_GUIDE_CN.md)** | **[Complete User Guide (EN)](docs/guides/COMPLETE_USER_GUIDE.md)**
- **[文档总导航 (`docs/`)](docs/README.md)** — 收录耳机校准 EQ AI 制作指南、`HeadphoneABMatcher` 使用指南、声学校准与 BRIR 标准、单盲听测报告与项目开发手册。

## 开源协议

基于 [MIT License](LICENSE) 开源。
