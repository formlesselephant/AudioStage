# AudioStage

[English](README.md) | 简体中文 | [全流程使用教程](docs/guides/COMPLETE_USER_GUIDE_CN.md) | [文档总导航](docs/README.md)

面向 Apple Silicon 的极简原生 macOS 菜单栏空间音频引擎、MIMO BRIR 房间卷积器与 Audio Unit 宿主，支持**全系统音频**、**Apple Music** 与**原生 12 声道 Dolby Atmos 7.1.4**。

100% 基于 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`Accelerate`、`CoreAudioKit`、`AppKit`、`ServiceManagement`）构建，零第三方依赖。

<p align="center">
  <img src="docs/assets/audiostage-demo.gif" alt="AudioStage Signal Monitor 实时 7.1.4 声场与 Bypass 对比演示" width="680" />
</p>

## 核心特性（`v3.8.0`）

- **双模式音频源路由（`Source ▸`）**：
  - **立体声捕获（`All System Audio` / `Selected Apps`）**：基于原生 Core Audio Process Tap 零驱动拦截全系统或指定应用音频，支持 `Exclude Calls` 自动排除通话/会议软件。
  - **原生多声道（`Atmos 7.1.4`）**：通过指向 `BlackHole 16ch` 的 16 声道 Core Audio Process Tap 接收真正的 12 声道离散音频（`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`），**无需麦克风权限、菜单栏零橙色麦克风指示灯**。内置实时立体声/多声道自动识别（`0 ms` 瞬时触发、`1.5 s` AutoMix 尾音保持、`40 ms` S-Curve 交叉淡化），Apple Music 混播立体声与杜比全景声歌单时全程无感自动切换。
- **原生零延迟 MIMO BRIR 卷积引擎（`Stage ▸`）**：
  - 基于 Apple Accelerate `vDSP_DFT_zrop` 实现均匀分块重叠保留（UPOLS）实时卷积。
  - 支持 `4ch`（2.0）、`7ch / 14ch`（HeSuVi 7.1）、`22ch`（Atmos 7.1.4）的 `.wav / .aiff / .caf` BRIR 文件，高精度 `AVAudioConverter` 重采样、自动对齐前置直达声与 LFE 峰值延迟，并在 `BRIR Auto Level` 内置 `-3.5 dB` 瞬态防削波余量。
  - **加载期全局中置 `0°` 对称化与 `5:3` `Center Focus`**：加载期自动消除 `C→L/C→R` 直达声 ITD/ILD 偏置并对齐 `FL+FR` 极性与相位（零实时 CPU 开销、完整保留 `> 15 ms` 后期混响去相关），搭配升级后的 `5:3`（`0.780 / 0.468`）线性矩阵，让人声结像稳固居中（9 套预设平均响度差 `-0.03 dB`）且保持开阔的立体声声场宽度。
  - **三分区 `Engine` 菜单**：清晰划分为 **`Built-in`**、**`BRIR Presets`**（9 套通过 8 项客观指标验收、按空间开阔度递增排序的正式房间预设）与 **`BRIR Personal`**（扫描 `BRIRs/Personal/`，供导入个性化 HRTF/BRIR 扩展）。
  - **Stereo** 与 **Atmos 7.1.4** 各自拥有独立的 `Engine` 与纯时间尺度 5 档 `Room Tail`（`Min · 32 ms`、`Short · 100 ms`、`Medium · 220 ms`、`Long · 450 ms`、`Full · 1.0 s`）。
- **透明前瞻峰值限制器与 `Auto Clip Guard`**：
  - **`2.0 ms` 前瞻、立体声联动、零过冲透明峰值限制器**（`-1.0 dBFS` ISP 安全上限、`-0.1 dBFS` 兜底、`50–180 ms` 自适应释放、低于上限 Bit-Perfect 零失真直通）。
  - **`Auto Clip Guard`**（默认开启，位于 `Output Gain ▸`）：当 `Output Gain > 0.0 dB` 且高动态触发限制器衰减超过 `1.5 dB` 时，以 `600 ms` 冷却自适应回退 `0.5–2.0 dB` 至 `0.0 dB` 下限。
- **全链路零爆破声切换与护耳设计**：
  - 切换 BRIR 房间、`Room Tail` 或 `BRIR Auto Level` 采用 `45 ms` 零停机真交叉淡化；`Built-in` / 插件切换采用零停机静音窗；重建设备前执行 `35 ms` 淡出 + `30 ms` DMA 排空。
  - `Atmos 7.1.4` 零双重衰减键盘音量镜像 + 首次接管新设备 **`42%` 安全初始音量**。
- **解耦 Audio Unit 插槽（`Plugin ▸`）**：
  - 支持 `None`（零插件开销）或任意已安装的 `aufx` 插件（推荐 **ZL Audio: ZL Equalizer 2** 加载 B&K 5128 最小相位耳机校准预设），按物理设备独立持久化参数状态，支持崩溃自动旁路恢复与可置顶独立窗口（`⌘E`）。
- **增益架构、按设备记忆与实时 `Signal Monitor`（`Settings ▸`）**：
  - **Pre-EQ `Atmos Gain`**（`-6 dB` ~ `+4 dB`，默认 `0 dB`）与 **Post-EQ `Output Gain`**（`-6.0 dB` ~ `+6.0 dB`，`0.0 dB` 无损直通），升级加固 **`Match Dry Level`**（`3.5 s` 采样窗 + `-3.5 dBFS` 峰值安全上限）。
  - **实时 `Signal Monitor` 浮窗（`⌘M`）**：可自由缩放（`348×216` 至 `820×460`，关闭时 `0.0%` 空闲开销），展示活跃 DSP 链路、采样率与总延迟（含非旁路时 `2.0 ms` 前瞻延迟）、30 Hz VU 阻尼声场监测（**Atmos 7.1.4** + 动态 **Stereo** 虚拟扬声器）、输出双声道峰值表（`1.5 s` Peak-Hold）、`Gain Delta`、`DSP Load` 与三态 **`Clean` / `Limit · -X.X dB` / `Clip · N`** 指示徽章。
  - **按设备独立配置档案 & `Launch at Login`**：为每台已启用输出设备独立记忆 AU 插件状态、Stereo/Atmos 声场、`Atmos Gain` 与 `Output Gain`，支持原生 `SMAppService` 开机自启、`Auto Sample Rate` 与 `Auto Standby`（静音 30 秒后 `0.0% CPU`）。

## 音频处理链路

```mermaid
flowchart LR
    S1["立体声捕获 或 Atmos 7.1.4"] --> R["实时自动 Stereo / Multichannel 路由"]
    R --> E1["Stereo 声场: Layout + 5:3 Center Focus + Engine + Room Tail"]
    R --> E2["Atmos 7.1.4 声场: Engine + Room Tail + Atmos Gain"]
    E1 --> AU["Audio Unit 插槽: None 或 aufx 插件"]
    E2 --> AU
    AU --> OG["Output Gain: 0 dB 直通 / 线性微调 / Auto Clip Guard"]
    OG --> LIM["2.0 ms 前瞻透明峰值限制器 (-1.0 dBFS ISP)"]
    LIM --> OUT["物理 DAC / 耳机输出"]
```

## 运行环境

- **Apple Silicon Mac（`arm64`）**
- **macOS 15.0+**（Swift 6 构建）
- **可选依赖**：[BlackHole 16ch](https://existential.audio/blackhole/)（用于 `Atmos 7.1.4`）与 **ZL Equalizer 2**（仅 AU 版，用于 Layer 2 耳机校准）
- **从源码构建**：仅需 Xcode Command Line Tools（`xcode-select --install`），无需完整 Xcode

## 快速开始

完整 **三层递进教程**（第一层：渲染架构与原理；第二层：基础配置与日常操作；第三层：进阶操作与全选项详解），请直接阅读 **[全流程使用与进阶教程](docs/guides/COMPLETE_USER_GUIDE_CN.md)**。

### 一、安装 AudioStage

#### 方式 1：国内高速离线完整包（免 GitHub / 零联网一键安装，推荐）
内含已签名的 `AudioStage.app`、9 套正式 BRIR 预设、离线依赖（官方 `BlackHole 16ch` 安装包 + `ZL Equalizer 2` AU 插件）及全量离线文档库（总计仅 `16 MB`）：
1. 前往 **[蓝奏云免登下载](https://wwbwb.lanzouc.com/b01jtn2uwd)**（提取码：**`hp5c`**）下载最新版 `AudioStage-v3.8.0-Offline-arm64.zip`。
2. 解压后右键打开 **`安装 AudioStage.command`**（或在终端输入 `bash ` 后将其拖入回车），按提示 30 秒完成全部安装并自动启动。

#### 方式 2：从 GitHub Releases 下载单应用包
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.8.0-arm64.zip`。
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

在 **Apple Music** 中打开 `音乐 ▸ 设置 ▸ 播放`，将 **杜比全景声** 设为 **始终打开**（或 **自动**）。AudioStage 会自动将 `BlackHole 16ch` 配置为 16 声道 `Atmos 7.1.4`，无需手动调整“音频 MIDI 设置”。

### 三、导入 9 套正式 BRIR 房间预设（可选）

配套 BRIR 预设包（`AudioStage-BRIR-Presets-v3.7.0.zip`，与 `v3.8.0` 加载期中置 `0°` 校准完全兼容）收录 9 套通过 8 项客观指标验收的正式房间预设，按空间开阔度递增排列：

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
