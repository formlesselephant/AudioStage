# AudioStage 项目架构规范、开发准则与协作指南（Handoff Playbook）

> 本文档提炼自 `AudioStage`（原 `MusicAUHost`）从 `v1.0.0` 到 `v3.5.1` 的完整演进历程与交互沉淀，专为在 **Gemini 新对话中无缝接力开发** 设计，可直接作为上下文或项目手册使用。

---

## 一、项目核心定位与产品理念

1. **极简原生原则（Zero Bloat & 100% Native）**
   - 仅依赖 Apple 原生框架（`CoreAudio`、`AudioToolbox`、`AVFAudio`、`Accelerate`、`CoreAudioKit`、`AppKit`、`SwiftUI`），**零第三方 SwiftPM 包依赖**。
   - **纯菜单栏驻留应用**（`LSUIElement = true`），无主窗口、无 Dock 图标、无后台驻留守护进程（Daemon）。
   - 退出即释放一切 Tap 与虚拟路由，系统瞬间无缝切回物理硬件直通。
2. **默认克制与按设备记忆**
   - **所有物理输出设备默认不接管（Passthrough）**，仅当用户在菜单栏显式勾选 `Enable` 后才记忆到白名单并在连接时自动介入。
   - 启用 `Auto Standby` 后，静音 30 秒自动卸载 IOProc 与 AU 实例，确保空闲状态 **`0.0% CPU` / `0` 空闲唤醒**，播放瞬间毫秒级热唤醒。
3. **护耳与安全红线（Ear-Safe First）**
   - 绝不为了弥补衰减而将物理耳机 / DAC 硬件音量拉高到 `100%`。
   - `Atmos 7.1.4` 模式下，键盘音量键 / 静音键调节 `BlackHole 16ch` 滑块后，状态实时镜像写入物理 DAC，AudioStage 从 Process Tap 截获未衰减的原幅信号，即使软件意外崩溃退出也绝对安全不炸耳。
   - 链路末尾固定串接 `-0.3 dBFS` 软限幅保护与 Raised-Cosine S-Curve 平滑包络。
4. **“先稳住主干，不乱动已调好的渲染链”**
   - 对已听感定型的声学链路保持高度敬畏：调整传输层、UI 或外围功能时，严格隔离边界，绝不顺手改动 `MIMOConvolverEngine` / `Discrete71HRTFEngine` / `SurroundHRTFEngine` 的系数、延迟与声场平衡。

---

## 二、运行环境、硬件与本地资产

### 1. 本机开发环境与实测外设
- **系统与工具链**：Apple Silicon（`arm64`）、macOS 15+（当前运行 macOS 27.2.1，Swift 6.4.2），仅使用 Xcode Command Line Tools（`swift build`），无完整 Xcode。
- **常用输出设备（各具不同 Core Audio 特性）**：
  - `External Headphones`（`BuiltInHeadphoneOutputDevice`）— 主力监听链路（常搭配 AIAIAI TMA-2 Studio: S05 MKII + E08 耳罩）
  - `ADAM Audio D3V` — 外置 USB 桌面音箱（注意：USB DAC 音量属性常暴露在元素 `1 / 2` 而非主元素 `0`，`CoreAudioHelpers` 已做兼容）
  - `Headphones`（USB Audio DAC）与 `MacBook Air Speakers`（`BuiltInSpeakerDevice`）
  - `BlackHole 16ch`（`BlackHole16ch_UID`）— 通过 Homebrew 安装，仅作为 `Atmos 7.1.4` 的虚拟输出格式载体
- **常用 AU 插件**：`AIAIAI: TMA-2 EQ Machine`（`aufx-Aeq1-Aiai`），支持 `fullState` 持久化与独立可置顶浮窗（`⌘E`）。

### 2. 本地 BRIR 资源规范（绝对保护区）
- 路径：`~/Library/Application Support/AudioStage/BRIRs/`（以及同目录下的 `Presets`、`Raw`）。
- **铁律**：**除非用户明确要求，绝不能擅自修改、删除、覆盖该目录下的任何 `.wav` 文件**（用户的 BRIR 预设由独立 sidechat 专门维护）。
- **当前已校准的 5 个标准文件**：
  - `Music - Dry Reference.wav`（`22ch`，`32.0 ms`）
  - `Music - Calypso Studio.wav`（`14ch`，`500.0 ms`）
  - `Music - WDR Control Room.wav`（`14ch`，`500.0 ms`）
  - `Atmos - ASH Cinema Room.wav`（`22ch`，`500.0 ms`）
  - `Atmos - BBC Reference Studio.wav`（`22ch`，`336.0 ms`）

---

## 三、代码架构与实时音频铁律

### 1. 仓库文件清单（[AudioStage](file:///Users/elephant/Developer/experiments/AudioStage)）

| 目录 | 文件与职责 |
|---|---|
| `App/` | [AudioStageApp.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/App/AudioStageApp.swift)（单实例入口）、[AppController.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/App/AppController.swift)（全局状态机与系统事件编排） |
| `Audio/` 核心调度 | [AudioPipelineCoordinator.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/AudioPipelineCoordinator.swift)（管线启停与零停机切换）、[RealtimeRenderEngine.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/RealtimeRenderEngine.swift)（RT IOProc 主引擎） |
| `Audio/` 采集与监控 | [ProcessTapManager.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/ProcessTapManager.swift)（立体声 & 16ch Process Tap）、[AggregateDeviceManager.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/AggregateDeviceManager.swift)、[VirtualReceiverManager.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/VirtualReceiverManager.swift)、[AudioSystemMonitor.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/AudioSystemMonitor.swift)、[AppleMusicStreamObserver.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/AppleMusicStreamObserver.swift)、[SampleRateController.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/SampleRateController.swift)、[AudioSourceCatalog.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/AudioSourceCatalog.swift)、[CoreAudioHelpers.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/CoreAudioHelpers.swift) |
| `Audio/` DSP 引擎 | [BRIRLibrary.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/BRIRLibrary.swift)、[MIMOConvolverEngine.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/MIMOConvolverEngine.swift)、[Discrete71HRTFEngine.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/Discrete71HRTFEngine.swift)、[SurroundHRTFEngine.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Audio/SurroundHRTFEngine.swift) |
| `AU/` | [AUPluginManager.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/AU/AUPluginManager.swift)、[AUStateStore.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/AU/AUStateStore.swift) |
| `UI/` & `Persistence/` | [StatusBarController.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/UI/StatusBarController.swift)、[PluginWindowController.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/UI/PluginWindowController.swift)、[PreferencesStore.swift](file:///Users/elephant/Developer/experiments/AudioStage/Sources/AudioStage/Persistence/PreferencesStore.swift) |
| `Resources/` & `scripts/` | [Info.plist](file:///Users/elephant/Developer/experiments/AudioStage/Resources/Info.plist)、[Entitlements.plist](file:///Users/elephant/Developer/experiments/AudioStage/Resources/Entitlements.plist)、[AppIcon.icns](file:///Users/elephant/Developer/experiments/AudioStage/Resources/AppIcon.icns)、[build-app.sh](file:///Users/elephant/Developer/experiments/AudioStage/scripts/build-app.sh)、[generate-icon.swift](file:///Users/elephant/Developer/experiments/AudioStage/scripts/generate-icon.swift) |

### 2. Core Audio 实时线程（IOProc）安全铁律
1. **零分配、零锁、零日志、零 ObjC 派发**：`RealtimeRenderEngine.processIO` 及全部被调用的 DSP 类内部严禁堆内存分配（预先 `.allocate()`）、严禁互斥锁与打印。
2. **Swift 6 并发隔离规则**：凡注册给 Core Audio HAL 线程或 IOProc 的闭包（包括 `AudioDeviceCreateIOProcIDWithBlock`、`AudioObjectAddPropertyListenerBlock`、`AVAudioConverter` 回调），必须在 **`nonisolated`** 上下文创建，绝对防止 Swift 6 隐式注入 `@MainActor` 运行时队列断言导致实时线程闪退。
3. **无麦克风纯 Process Tap 捕获架构（v3.5.0+）**：
   - `Atmos 7.1.4` 与 Stereo 模式**统一走 Core Audio Process Tap**（仅依赖 `NSAudioCaptureUsageDescription`，绝不把 `BlackHole 16ch` 作为 Input Sub-Device 挂载，也绝不引入 `AVCaptureDevice` / 麦克风权限，从而彻底消除菜单栏橙色麦克风指示灯）。
   - `ProcessTapManager` 使用 `.muted` 防止采样率切换或停机时漏音；`AudioSystemMonitor` 始终盯住真实物理输出设备，并监听 `kAudioHardwarePropertyDevices` 处理热插拔，控制中心切走后切回（无论是点回耳机还是点回 `BlackHole 16ch`）均按方案 A 保持 `Atmos 7.1.4` 并立即恢复。

### 3. 声学引擎核心规范（已验证定稿参数）
- **零停机平滑切换矩阵**：
  - BRIR ↔ BRIR / Room Tail / Auto Level：45 ms 零停机双缓冲真交叉淡化（无静音断层）。
  - Built-in ↔ BRIR / AU 插件切换：零停机静音窗原子切换（IOProc 保持跑纯零，不调 `AudioDeviceStop`）。
  - 聚合设备重建（`Enable` / `Source` / 采样率切换）：35 ms S-Curve 淡出 + 30 ms 纯零 DMA 排空保持后再停机。
- **Stereo 空间与 BRIR 调校基准**：
  - `< 200 Hz` 互补分频低音 **100% 锁死在前置 `FL / FR`**（保持鼓点紧凑，不对 Stereo 单独拆 `.1` LFE）。
  - **`Center Focus`**：默认开启（在无中置 `Built-in` / `4ch` / `Layout · Off` 时同步置灰）；以实测最佳 `4:3` 比例加 `-0.93 dB` 互相关响度校准（`gFrontMid = 0.718`、`gC = 0.539`）把 `> 200 Hz` Mid 锚定至真实 `0°` 中置，保证开关前后宽混音总响度漂移 `< ±0.3 dB`。
  - **独立 5 档 `Room Tail`**：`Dry · 32 ms` / `Tight · 90 ms` / `Control · 180 ms`（Stereo 默认） / `Studio · 340 ms` / `Full · 500 ms`（Atmos 默认），文件不超档位时仅做 2 ms 末梢微收尾。
  - **LFE 与响度归一化**：`BRIRLibrary` 自动检测前置直射峰值延迟用于对齐 LFE；`BRIR Auto Level` 使用 `150 Hz–6 kHz` 粉红噪声单全局标量，100% 不改频响与 ILD/ITD；Atmos 默认额外补偿 `+2 dB`（可调 `-3 ~ +8 dB`）。

---

## 四、UI 与交互设计规范

1. **语言与文案红线**
   - **应用内全部 UI 强制纯英文**。
   - **严禁出现括号解释性文字**（例如禁止 `Wide Envelopment (Rear)`、`Control (180 ms)` 这类格式），信息分组与参数一律用原生点分隔 **`·`** 表达（如 `Layout · Surround 6.0`、`Room Tail · Control`、`Dry · 32 ms`）。
2. **极简 8 项一级菜单与状态视觉**
   - 顶栏图标：极简 3 条竖线 EQ 模板图标，透明度随状态缩放；自定义 Header 视图带颜色小圆点：
     - 绿（Stereo Active）、青（Atmos / EQ Only / Atmos Passthrough）、橙（Bypassed）、蓝（Standby）、灰（Passthrough / Waiting）、红（Error / 权限引导）。
   - 主菜单：Header → `Enable` → `Bypass ⌘B` → `Source ▸` → `Stage ▸` → `Open <Plugin> ⌘E` → `Plugin ▸` → `Settings ▸` → `Quit AudioStage ⌘Q`（使用原生 `NSMenuItem.sectionHeader(title:)`）。
   - `Stage ▸` 对称呈现：Stereo（`Layout`、`Engine`、`Room Tail`、`Center Focus`）与 Atmos 7.1.4（`Engine`、`Room Tail`）各自独立且支持活跃态 `· Active` 指示。
   - 快捷对比：`Option + 左键` 或 `右键` 点击菜单栏图标直接切换 `Bypass`。

---

## 五、工程执行、测试与发布 SOP

### 1. 开发与验证流水线
1. **先设计/规划，再动手（尤其针对状态机或听感改动）**：重要或高风险改造前先做只读排查、给出明确规划，获确认后再落代码。
2. **先测试、后集成、再安装**：
   - 任何涉及 DSP 系数、交叉淡化、声场路由的修改，必须先在 `scratch/`（`<appDataDir>/brain/<conversation-id>/scratch/`）编写独立 Swift 验证脚本，量化检测：**响度漂移（dB）**、**频段平衡**、**样本级接缝跳变 `max |Δy|`**、**零 NaN/Inf**、**`96 kHz / 512 frames` 实时耗时占比（目标 `< 15%` 预算 `5.33 ms`）**。
   - 涉及主观听感取舍（如 `Center Focus` 比例与分频点）时，导出 `-16 dBFS RMS` 严格等响度拉平的对照 `.wav` 供耳机盲听定案，绝不凭理论拍脑袋。
3. **唯一安装副本原则**：
   - 打包使用 `./scripts/build-app.sh`（ad-hoc 签名）；
   - 安装时退出旧进程，覆盖单一副本 `/Applications/AudioStage.app` 并**立刻删除项目内的 `build/` 目录**（避免 Spotlight 启动或 TCC 权限分裂冲突），最后重启验证版本号与 `pgrep` PID。

### 2. Git 与 GitHub Release 规范
- 当前仓库：`formlesselephant/AudioStage`（`ssh` + `gh` CLI）。
- 仅在用户明确说“发布至 gh / 发布”后才提交打标签并发布。
- 提交注意剔除临时规划草稿（如 `PLAN_ATMOS_SILENCE.md`），同步更新 `Resources/Info.plist` 版本号、英文 [README.md](file:///Users/elephant/Developer/experiments/AudioStage/README.md) 与中文 [README_CN.md](file:///Users/elephant/Developer/experiments/AudioStage/README_CN.md)。
- **Release 资产双包标配**：每次正式发布同步打包并上传两个压缩包：
  1. `AudioStage-vX.Y.Z-arm64.zip`（`ditto -c -k --sequesterRsrc --keepParent /Applications/AudioStage.app ...`）
  2. `AudioStage-BRIR-Presets-vX.Y.Z.zip`（包含当前本地调校好的 5 个 BRIR 文件）

---

## 六、用户协作习惯与沟通偏好

1. **沟通语言与表达风格**
   - 默认全程使用**简洁、直接的中文**回答（应用内文字仍严格纯英文）。
   - **禁止使用 ASCII 字符画框图**；流程图、信号链与结构图一律使用 `mermaid`（优先横向 `flowchart LR`），且节点标签必须用双引号包住单行纯文本，**严禁在 `mermaid` 标签内写 `<br/>` 或小括号 `()`** 防止渲染乱码。
   - 所有提及的项目代码或结果文件都必须带可点击的 `[文件名](file://绝对路径)` 链接。
2. **指令遵循红线**
   - 遇到用户说 **“先不要做改动 / 只读检查 / 规划，不要执行 / 开始规划测试”** 时，**严格只读排查与输出方案**，绝对不编辑任何源码文件。
   - 使用工具前先检查本地已装环境；**如本地缺少工具必须先征求用户同意，绝不擅自安装任何新软件或依赖**。
   - 只汇报亲眼运行观察到的真实文件、数据与结果，不猜不编。
3. **听感驱动 + 数据实证**
   - 用户对声场结像、人声密度、声像距离感、微弱底噪、切换瞬间咔哒声极其敏感，反馈往往一针见血。
   - 面对听感反馈时，最佳实践是：**先从实际波形 / DRR / ILD / 频响测量找物理成因 → 用数字解释清楚“为什么会听出这个差异” → 给出克制且等响度对齐的备选方案让真耳裁决**。
4. **演进节奏偏好**
   - 喜欢按清晰阶段小步快跑、每步测通再推向 GitHub；新引入的主观功能（如 `Wide Envelopment`、`BRIR Auto Level`、`Center Focus`）习惯保留独立开关并记住状态，确保随时可对比与回退。
