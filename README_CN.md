# AudioStage

[English](README.md) | 简体中文

面向 Apple Silicon 的极简原生 macOS 菜单栏空间音频引擎、MIMO BRIR 房间卷积器与 Audio Unit 宿主，支持**全系统音频**、**Apple Music** 与**原生 12 声道 Dolby Atmos 7.1.4**。

100% 基于 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`Accelerate`、`CoreAudioKit`、`AppKit`、`ServiceManagement`）构建，零第三方依赖。

---

## 核心特性

- **双模式音频源路由（`Source ▸`）**：
  - **立体声捕获（`All System Audio` / `Selected Apps`）**：基于原生 Core Audio Process Tap 零驱动拦截全系统或指定应用音频，支持 `Exclude Calls` 自动排除通话/会议软件。
  - **原生多声道（`Atmos 7.1.4`）**：通过指向 `BlackHole 16ch` 的 16 声道 Core Audio Process Tap 接收真正的 12 声道离散音频（`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`），**无需麦克风权限、菜单栏零橙色麦克风指示灯**。内置实时立体声/多声道自动识别（`0 ms` 瞬时触发、`1.5 s` AutoMix 尾音保持、`40 ms` S-Curve 交叉淡化），Apple Music 混播立体声与杜比全景声歌单时全程无感自动切换。
- **原生零延迟 MIMO BRIR 卷积引擎（`Stage ▸`）**：
  - 基于 Apple Accelerate `vDSP_DFT_zrop` 实现均匀分块重叠保留（UPOLS）实时卷积。
  - 支持 `4ch`（2.0）、`7ch / 14ch`（HeSuVi 7.1）、`22ch`（Atmos 7.1.4）的 `.wav / .aiff / .caf` BRIR 文件，高精度 `AVAudioConverter` 重采样并自动对齐前置直达声与 LFE 峰值延迟。
  - **`Center Focus`（支持中置的立体声 BRIR 默认开启）**：保持 `< 200 Hz` 低频 100% 锁在前置 `FL / FR`，将 `> 200 Hz` 人声核心等响度（`±0.3 dB`）锚定至 BRIR 真实 `0°` 中置声道，消除传统双音箱 `1–2.5 kHz` 虚拟中置梳状滤波凹陷。
  - **Stereo** 与 **Atmos 7.1.4** 各自拥有独立的 `Engine` 与 5 档 `Room Tail`（`Dry · 32 ms`、`Tight · 90 ms`、`Control · 180 ms`、`Studio · 340 ms`、`Full · 500 ms`）。
  - 零外部文件也可开箱即用：内置 **BS2B + Apple `AUSpatialMixer`（`HRTFHQ`）** 立体声声场引擎与 **12 声道混合 HRTF** 全景声引擎。
- **全链路零爆破声（Click-Free）切换**：
  - 切换 BRIR 房间、调整 `Room Tail` 或开关 `BRIR Auto Level` 时采用 **45 ms 零停机真交叉淡化**（无静音断层、不中断硬件 DAC）。
  - `Built-in` 与 Custom BRIR 互切、切换 AU 插件采用**零停机静音窗原子切换**。
  - 重建聚合设备前强制执行 `35 ms` 淡出 + `30 ms` 纯零 DMA 排空。
- **无损直通音量镜像与护耳机制**：
  - `Atmos 7.1.4` 模式下 Process Tap 在驱动衰减前直接截获原幅 0 dBFS 浮点信号，同时键盘音量键/静音键实时镜像到物理 DAC；绝不将物理耳机音量拉满到 100%，异常退出也绝对安全。
- **解耦 Audio Unit 插槽（`Plugin ▸`）**：
  - 支持 `None`（零插件开销）或任意已安装的 `aufx` 插件（如 **AIAIAI: TMA-2 EQ Machine**、**Apple: AUNBandEQ**），参数独立落盘持久化、支持插件进程异常崩溃自动旁路恢复，并提供可置顶独立窗口（`⌘E`）。
- **增益架构、按设备记忆与实时信号监测（`Settings ▸`）**：
  - **Pre-EQ `Atmos Gain`**（`-6 dB` ~ `+4 dB`，默认 `0 dB`）：精准平衡杜比全景声与立体声响度差，不影响 Bypass 干声参考。
  - **Post-EQ `Output Gain`**（`-6.0 dB` ~ `+6.0 dB`，`0.0 dB` 无损直通）：Stereo 与 Atmos 共享统一输出裕量，内置峰值防爆 **`Match Dry Level`**（`-2.0 dBFS` 安全上限）。
  - **实时 `Signal Monitor` 浮窗（`⌘M`）**：可自由缩放、默认置顶，完整展示活跃 DSP 链路、采样率与缓冲延迟、30 Hz VU 阻尼声场监测（Atmos 7.1.4 类圆 7 柱 + 内圈 4 光学呼吸圆点 + `120 Hz` 滤波后 `LFE` 独立柱，Stereo 自动切换近场双柱）、输出双声道峰值表（`1.5 s` Peak-Hold）、`Gain Delta`、`DSP Load` 与防抖 `Clean / Clip` 指示（关闭浮窗时 `0.0%` 空闲开销）。
  - **按设备独立配置档案 & `Launch at Login`**：为每台已启用输出设备独立记忆 AU 插件、Stereo/Atmos 声场、`Atmos Gain` 与 `Output Gain`，并支持原生 `SMAppService` 开机自启。
  - `Auto Sample Rate`（Apple Music 无损逐曲精确匹配采样率，常规媒体 `96 → 48 kHz` 阶梯）、`BRIR Auto Level` 与 `Auto Standby`（静音 30 秒后 `0.0% CPU`）。

---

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

---

## 运行环境

- **Apple Silicon Mac（`arm64`）**
- **macOS 15.0+**（Swift 6 构建）
- **使用 `Atmos 7.1.4` 可选依赖**：[BlackHole 16ch](https://existential.audio/blackhole/)
- **从源码构建**：仅需 Xcode Command Line Tools（`xcode-select --install`），无需完整 Xcode

---

## 安装与使用教程

### 一、安装 AudioStage

#### 方式 1：直接下载预编译版本（推荐）
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.6.0-arm64.zip`。
2. 解压后将 `AudioStage.app` 拖入 `/Applications/`。
3. 由于开源版本采用本地自签名（未经过 Apple 公证），首次打开前需在终端执行一次解除隔离命令：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. 在 `/Applications` 或 Spotlight 中启动 **AudioStage**。

#### 方式 2：从源码构建
```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

---

### 二、安装 `BlackHole 16ch`（仅使用 `Atmos 7.1.4` 时需要）

如果只使用立体声模式（`All System Audio` / `Selected Apps`），**完全无需安装 BlackHole**，可跳过本节。

若希望在 Apple Music、Infuse、IINA 中启用原生 12 声道 **Dolby Atmos 7.1.4**：

1. 通过 Homebrew 安装 `BlackHole 16ch`（或从 [existential.audio/blackhole](https://existential.audio/blackhole/) 下载官方安装包）：
   ```bash
   brew install blackhole-16ch
   ```
2. **重启 Mac**（macOS Core Audio HAL 需要重启才能加载虚拟音频驱动）。
3. **无需手动配置“音频 MIDI 设置”**：切换到 `Source ▸ Atmos 7.1.4` 时，AudioStage 会自动将 `BlackHole 16ch` 配置为 Apple 16 声道 `Atmos 7.1.4` 扬声器布局并同步采样率。
4. 在 **Apple Music** 中打开 `音乐 ▸ 设置 ▸ 播放`，将 **杜比全景声** 设为 **始终打开**（或 **自动**）。

---

### 三、导入精选 BRIR 房间预设（可选）

`v3.5.1` Release 附带了 5 个已调校完成的 BRIR 房间文件（`AudioStage-BRIR-Presets-v3.5.1.zip`）：

| 预设文件 | 声道数 | 时长 | 推荐使用场景 |
|---|---|---|---|
| `Music - Dry Reference.wav` | 22ch (7.1.4) | 32 ms | 极干净的无混响参考外化声场 |
| `Music - Calypso Studio.wav` | 14ch (7.1) | 500 ms | 立体声听歌推荐（建议搭配 `Control · 180 ms`） |
| `Music - WDR Control Room.wav` | 14ch (7.1) | 500 ms | 紧凑监听控制室（建议搭配 `Tight` / `Control`） |
| `Atmos - ASH Cinema Room.wav` | 22ch (7.1.4) | 500 ms | 含完整天空声道的影院房间（建议 `Full · 500 ms`） |
| `Atmos - BBC Reference Studio.wav` | 22ch (7.1.4) | 336 ms | 含完整天空声道的参考审片室（建议 `Studio` / `Full`） |

**导入步骤：**
1. 在 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载并解压 `AudioStage-BRIR-Presets-v3.5.1.zip`。
2. 点击菜单栏 **AudioStage** 图标 → `Stage ▸ Open BRIR Folder`（自动打开 `~/Library/Application Support/AudioStage/BRIRs/`）。
3. 将 5 个 `.wav` 文件拖入该目录，重新打开菜单即可在 `Stage ▸ Engine` 中直接选用。

---

### 四、首次运行权限与日常操作

1. 插上耳机或连接 DAC，启动 **AudioStage**。
2. 点击菜单栏图标，勾选 **`Enable`** 启用当前输出设备（所有设备默认直通，仅标记过的设备会被记忆并接管）。
3. **系统音频捕获权限**：首次启用时系统会弹出 **仅系统音频录制** 权限请求，点击允许即可（立体声与 `Atmos 7.1.4` 共用该权限，无需任何麦克风权限）。
4. **快捷操作与指示灯**：
   - `Option + 左键` 或 `右键` 点击菜单栏图标：一键快速切换 **Bypass** 做 A/B 对比。
   - 快捷键：`⌘B` Bypass、`⌘E` 打开插件窗口、`⌘M` 信号监测浮窗、`⌘R` 重新连接、`⌘Q` 退出。
   - 状态圆点颜色：**绿色**（立体声运行中）、**青色**（Atmos 活跃）、**橙色**（Bypass 直通对比）、**蓝色**（自动休眠）、**灰色**（直通/等待音频）、**红色**（错误/缺少权限）。

---

## 开源协议

基于 [MIT License](LICENSE) 开源。
