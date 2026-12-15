# MusicAUHost

[English](README.md) | 简体中文

专为 **Apple Music** 打造的极简、零虚拟驱动 macOS 菜单栏 Audio Unit 宿主工具。

由 **Gemini4neon** 开发，100% 基于 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`CoreAudioKit`、`AppKit`、`SwiftUI`），零第三方包依赖。

---

## 为什么做 MusicAUHost？

在 macOS 上用 Apple Music 听歌时，如果想挂接第三方 Audio Unit 耳机校准/均衡插件（例如 **AIAIAI TMA-2 EQ Machine** 或系统自带的 **AUNBandEQ**），传统方案往往需要安装 BlackHole / Loopback 等虚拟声卡驱动，或常驻笨重的全局音频后台。

**MusicAUHost** 直接利用 macOS 原生 **Core Audio Process Tap** API 在内存中截取 `Music.app` 音频流——无需虚拟声卡、无常驻后台守护进程，退出瞬间恢复 Apple Music 硬件直出。

---

## 核心特性

- **零虚拟声卡驱动 & 干净退场**：通过 `AudioHardwareCreateProcessTap` 截取 `com.apple.Music` 并静音原声输出，挂载至带漂移补偿的内存级私有聚合设备（`AudioAggregateDevice`）；退出时严格按序销毁，Apple Music 瞬间恢复原生直出。
- **兼容任意 `aufx` 插件 & 状态持久化**：自动枚举系统已安装的所有 Audio Unit Effect（`aufx`）插件，优先默认选中 `AIAIAI: TMA-2 EQ Machine`；自动保存并恢复每个插件的完整状态（`fullState`）；支持在可置顶的独立悬浮窗中加载原生插件界面（失败时自动回退至 `AUGenericViewController`）。
- **Apple Music 自动采样率切换**：实时追踪 Apple Music 当前播放及无缝切歌（Gapless）队列的源采样率，自动同步切换 DAC 硬件标称采样率（支持 44.1 kHz 至 384 kHz）。
- **Dolby Atmos 自动直通**：检测到杜比全景声曲目时自动临时释放接管，保留系统原生全景声渲染。
- **混合式空间音频引擎（Spatial）**：
  - `Off` — 关闭空间处理
  - `Nearfield` — BS2B（Chu Moy）近场音箱串音，低频/单声道 0.000 dB 平直响应
  - `Surround 4.0` / `Surround 6.0` — BS2B 前置声场 + 160 Hz 以上 4 级 Schroeder 全通去相关侧/后环绕声道，经 Apple 原生 `AUSpatialMixer`（`HRTFHQ`）双耳渲染
  - `Wide Envelopment` — 可独立开关的宽广包围感增强
- **全链路无爆音平滑过渡**：采样率自适应的升余弦 S 曲线淡入淡出与无锁热挂载/卸载，覆盖 Spatial 模式切换、Bypass、插件切换、Enable 开关、Atmos 直通以及 DAC 采样率切换，末端内置 `-0.3 dBFS` 透明软削波保护。
- **按设备白名单接管 & 闲置零占用**：所有输出设备默认直通（Passthrough），仅对手动开启 `Enable` 的设备记忆并自动接管；直通或等待 Music 启动时彻底卸载插件与界面（`0.0% CPU`、`0` 闲置唤醒）。
- **极简菜单栏交互**：
  - 纯图标 3 柱 EQ 菜单栏指示器（无冗余文字）
  - 菜单栏图标支持 `Option + 左键` 或 `右键` 一键秒切 Bypass 对比听感
  - 快捷键：`⌘B` Bypass、`⌘E` 打开插件界面、`⌘R` 重新连接、`⌘Q` 退出

---

## 音频处理链路

```mermaid
flowchart LR
    A["Apple Music<br/>Process Tap"] --> B["空间音频阶段<br/>BS2B 前置 + AUSpatialMixer HRTFHQ"]
    B --> C["Audio Unit 插件<br/>如 TMA-2 EQ Machine"]
    C --> D["透明软削波保护<br/>-0.3 dBFS"]
    D --> E["主输出 S 曲线<br/>平滑淡入淡出"]
    E --> F["物理输出设备<br/>DAC / 耳机"]
```

---

## 系统要求

- **Apple Silicon Mac（`arm64`）**
- **macOS 15.0+**（Swift 6 构建，已在最新 macOS / Apple Silicon 环境实测通过）
- **从源码构建**：仅需 Xcode Command Line Tools（`xcode-select --install`），**无需**安装完整版 Xcode

---

## 安装方式

### 方式一：直接下载成品包（Releases）

1. 前往 [GitHub Releases](https://github.com/formlesselephant/MusicAUHost/releases) 下载 `MusicAUHost-v1.0.0-arm64.zip`。
2. 解压后将 `MusicAUHost.app` 拖入 `/Applications/`（应用程序目录）。
3. 由于本开源版本使用本地 ad-hoc 签名（未做 Apple Developer 付费公证），首次打开前请在终端执行一次命令移除隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/MusicAUHost.app
   ```
4. 在应用程序目录或聚焦搜索（Spotlight）中启动 **MusicAUHost**。

### 方式二：从源码一键构建

```bash
git clone https://github.com/formlesselephant/MusicAUHost.git
cd MusicAUHost
./Scripts/build-app.sh
cp -R build/MusicAUHost.app /Applications/
open /Applications/MusicAUHost.app
```

---

## 首次使用说明

1. 打开 **Apple Music** 并连接你的耳机或外置 DAC。
2. 点击顶部菜单栏的 **MusicAUHost** 图标，勾选 **Enable** 启用当前输出设备的接管（所有设备默认直通，勾选后自动记忆）。
3. 首次启用时，macOS 会弹出“仅系统音频录制 / 音频捕获”权限提示，点击允许即可。
4. 在 **Plugin** 子菜单中选择想使用的 Audio Unit，或按 `⌘E` 打开插件界面调音。

---

## 目录结构

- `Sources/MusicAUHost/App/` — 单实例入口、退出清理与应用状态协调
- `Sources/MusicAUHost/Audio/` — Process Tap、私有聚合设备、实时安全 IOProc 渲染引擎、HRTF 环绕引擎、HAL 监听器、Apple Music 流日志观测器与 DAC 采样率控制器
- `Sources/MusicAUHost/AU/` — Audio Unit 枚举、实例化、参数监听与 `fullState` 持久化
- `Sources/MusicAUHost/UI/` — 极简菜单栏控制器与可置顶插件窗口控制器
- `Sources/MusicAUHost/Persistence/` — 设备白名单与用户偏好存储
- `Scripts/` — 一键构建 `.app` 脚本与图标生成脚本

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
