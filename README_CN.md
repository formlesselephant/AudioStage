# AudioStage

[English](README.md) | 简体中文

极简、零虚拟声卡驱动的 macOS 菜单栏**通用空间音频引擎与 Audio Unit 宿主**，全面支持**全系统音频、Apple Music 与影视播放器**（原名 **MusicAUHost**）。

由 **Gemini4neon** 开发，100% 基于 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`CoreAudioKit`、`AppKit`、`SwiftUI`），零第三方包依赖。

---

## 为什么做 AudioStage？

在 macOS 上听 Apple Music 或使用 Infuse、IINA、浏览器看电影/视频时，如果想挂接第三方 Audio Unit 耳机频响校准插件（例如 **AIAIAI TMA-2 EQ Machine** 或系统自带的 **AUNBandEQ**），或者体验耳机空间环绕声场，传统方案通常需要安装 BlackHole / Loopback 等虚拟声卡驱动，或常驻笨重的全局后台进程。

**AudioStage** 直接利用 macOS 原生 **Core Audio Process Tap** API 在内存中捕获全系统或指定应用音频——无需安装虚拟声卡、无常驻后台守护进程，闲置自动休眠至 `0.0% CPU`，退出瞬间恢复系统硬件直出。

---

## 核心特性

- **通用多音源捕获（`Source ▸`）**：
  - **`All System Audio`**（默认）——基于 `CATapDescription(stereoGlobalTapButExcludeProcesses:)` 零驱动接管全系统音频。
  - **`Exclude Calls`**——自动排除语音/视频通话进程（FaceTime / `avconferenced`、Zoom、Teams、腾讯会议、Discord、Slack、Webex 等），避免通话被叠加空间上混或 EQ。
  - **按应用多选**——自由勾选任意运行中的应用（Apple Music、Infuse、IINA、TV、自动映射 `WebKit.GPU` 的 Safari、Chrome、Arc、Firefox、Spotify 等）。
- **可独立开关的 AU 插件槽（`Plugin ▸`）**：
  - **`None`**——彻底卸载 AU 实例（零插件开销），纯享原生空间音频引擎。
  - **任意已安装 `aufx` 插件**——枚举系统全部 Audio Unit Effect 插件，优先默认选中 `AIAIAI: TMA-2 EQ Machine`；独立持久化每个插件的 `fullState`；支持在可置顶的独立悬浮窗中加载原生界面（失败时自动回退至 `AUGenericViewController`）。
- **混合式空间音频引擎（`Spatial ▸`）**：
  - `Off` — 关闭空间处理
  - `Nearfield` — BS2B（Chu Moy）近场音箱串音，低频/单声道 0.000 dB 平直响应
  - `Surround 4.0` / `Surround 6.0` — BS2B 前置声场 + 160 Hz 以上 4 级 Schroeder 全通去相关侧/后环绕声道，经 Apple 原生 `AUSpatialMixer`（`HRTFHQ`）双耳渲染
  - `Wide Envelopment` — 可独立开关的宽广包围感增强
- **智能采样率仲裁（`Auto Sample Rate`）**：
  - **Apple Music 发声时**：实时追踪当前及无缝切歌（Gapless）曲目的源采样率，自动同步切换 DAC 标称采样率（支持 44.1 kHz 至 384 kHz）。
  - **影视 / 通用应用发声时**（如 Music 暂停/关闭后播放 Infuse、Safari、Chrome）：自动切换至 **`96 kHz`**（48 kHz 影视音轨精确 2× 整数倍，降低 IIR 均衡高频弯曲并扩大软削波余量）；不支持 96 kHz 的设备自动降级为 **`48 kHz`**，单采样率设备不打扰。
  - **零漏音平滑切换**：切采样率期间保活 `.muted` Process Tap 杜绝漏音碎片，将 AU 与空间引擎重分配与硬件重锁并行重叠，并采用信号触发式 45 ms 余弦 S 曲线淡入，精准对齐恢复出声后的首个采样点。
- **杜比全景声无断流响应（`Atmos Mode ▸`）**：
  - **`EQ Only`**（默认）——Apple Music 播放 Atmos / 多声道曲目时，无锁 40 ms 平滑淡出 Spatial 上混（**零 IOProc 停流、不断音**），保留耳机 EQ 频响校准。
  - **`Full Passthrough`**——完全释放接管，将音频交给系统原生空间音频硬件（如 AirPods）。
  - **`Full Processing`**——不做特殊干预，保持 Spatial 与 EQ 全部开启。
- **智能空闲休眠（`Auto Standby`）与设备白名单**：
  - 所有输出设备默认直通（Passthrough），仅对手动勾选 `Enable` 的设备记忆并自动接管。
  - **`Auto Standby`**（可开关，默认开启）：通过 Core Audio 事件监听活跃发声进程，连续 30 秒无声自动停流并卸载 AU（`0.0% CPU`、`0` 闲置唤醒），一旦恢复播放瞬间唤醒平滑淡入。
- **极简菜单栏交互**：
  - 纯图标 3 柱 EQ 指示器 + 6 色状态圆点（绿：正常处理，青：Atmos 模式，橙：Bypass 旁路，蓝：Standby 休眠，灰：直通/待命，红：异常/待授权）
  - 菜单栏图标支持 `Option + 左键` 或 `右键` 一键秒切 Bypass 对比听感
  - 快捷键：`⌘B` Bypass、`⌘E` 打开插件界面、`⌘R` 重新连接、`⌘Q` 退出

---

## 音频处理链路

```mermaid
flowchart LR
    A["音源层<br/>全系统音频 / 指定应用多选"] --> B["空间音频阶段<br/>BS2B 前置 + AUSpatialMixer HRTFHQ"]
    B --> C["Audio Unit 插件槽<br/>None 无插件 / 任意 aufx 插件"]
    C --> D["透明软削波保护<br/>-0.3 dBFS"]
    D --> E["主输出 S 曲线<br/>平滑淡入淡出"]
    E --> F["物理输出设备<br/>DAC / 耳机"]
```

---

## 系统要求

- **Apple Silicon Mac（`arm64`）**
- **macOS 15.0+**（Swift 6 构建，已在最新 macOS 27 / Apple Silicon 环境实测通过）
- **从源码构建**：仅需 Xcode Command Line Tools（`xcode-select --install`），**无需**安装完整版 Xcode

---

## 安装方式

### 方式一：直接下载成品包（Releases）

1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v2.0.0-arm64.zip`。
2. 解压后将 `AudioStage.app` 拖入 `/Applications/`（应用程序目录）。
3. 由于本开源版本使用本地 ad-hoc 签名（未做 Apple Developer 付费公证），首次打开前请在终端执行一次命令移除隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
4. 在应用程序目录或聚焦搜索（Spotlight）中启动 **AudioStage**。

### 方式二：从源码一键构建

```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

---

## 首次使用说明

1. 连接你的耳机或外置 DAC 并启动 **AudioStage**。
2. 点击顶部菜单栏的 **AudioStage** 图标，勾选 **Enable** 启用当前输出设备的接管（所有设备默认直通，勾选后自动记忆）。
3. 首次启用时，macOS 会弹出“仅系统音频录制 / 音频捕获”权限提示，点击允许即可。
4. 在 **Source**、**Spatial** 与 **Plugin** 子菜单中按需组合音源、空间模式与 AU 插件（可选 `None` 无插件模式，或按 `⌘E` 打开插件界面调音）。

---

## 目录结构

- `Sources/AudioStage/App/` — 单实例入口、退出清理与应用状态协调
- `Sources/AudioStage/Audio/` — 通用多音源 Process Tap、应用目录与 Helper 映射、私有聚合设备、实时安全 IOProc 渲染引擎、HRTF 环绕引擎、HAL 活跃监控器、Apple Music 流日志观测器与事件驱动 DAC 采样率控制器
- `Sources/AudioStage/AU/` — Audio Unit 枚举、可选 `None` 模式、实例化、参数监听与 `fullState` 持久化
- `Sources/AudioStage/UI/` — 极简菜单栏控制器与可置顶插件窗口控制器
- `Sources/AudioStage/Persistence/` — 设备白名单与用户偏好存储
- `Scripts/` — 一键构建 `.app` 脚本与图标生成脚本

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
