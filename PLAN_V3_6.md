# AudioStage v3.6 升级与重构方案（Phase 1 – Phase 4 定稿）

> **当前基线**：`v3.5.1`（macOS 15.0+ / Apple Silicon / Swift 6 / 零第三方依赖）  
> **文档范围**：本方案涵盖全部已定稿的 **Phase 1 – Phase 3**（18 项代码、实时安全、性能与工程优化）与 **Phase 4**（极简原生体验与可观测性增强）。

## 一、核心红线与约束

1. **声学渲染零偏移**：严禁修改 `MIMOConvolverEngine` / `Discrete71HRTFEngine` / `SurroundHRTFEngine` 已定型的声学系数、延迟与声场平衡；所有涉及 DSP/卷积的改动必须通过独立 Swift 脚本验证数学等价（脉冲误差 `< 1e-6`、响度漂移 `0.00 dB`）。
2. **本地资产绝对保护**：严禁修改、覆盖或删除 `~/Library/Application Support/AudioStage/BRIRs/`（及同级 `Presets`、`Raw`）下的任何文件。
3. **实时线程铁律**：`RealtimeRenderEngine.processIO` 及所有 RT 路径严格零堆分配、零锁、零日志、零 ObjC 派发；Core Audio / `AVAudioConverter` 回调闭包必须在 `nonisolated` 上下文构造。
4. **纯 Process Tap 与极简原生**：不引入麦克风权限、不挂载 `BlackHole 16ch` 为输入设备、不引入第三方依赖；应用内文案强制纯英文、`·` 分隔、零括号解释，维持 8 项一级菜单结构。

```mermaid
flowchart LR
    P1["Phase 1 · 实时安全与硬件兼容"] --> P2["Phase 2 · 零声学变动 RT 性能与稳健性"]
    P2 --> P3["Phase 3 · 菜单栏轻量化与工程卫生"]
    P3 --> P4["Phase 4 · 极简功能与渲染监测"]
    P4 --> Verify["统一打包与单一副本验证"]
```

## 二、18 项优化全量映射

| # | 优化项摘要 | 归属阶段 | 涉及文件 |
|---|---|---|---|
| 1 | Stereo Capture 复合声卡防串麦（改读尾部 Process Tap） | Phase 1 | [RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift) |
| 2 | Release `-O` 旧 BRIR 引擎 UAF 与 40 ms 等待上限不足 | Phase 1 | [AudioPipelineCoordinator.swift](Sources/AudioStage/Audio/AudioPipelineCoordinator.swift) |
| 3 | BRIR Crossfade 提交时双原子变量读取顺序撕裂 | Phase 1 | [RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift) |
| 4 | 6 条并发 Pipeline Task 串行化，消除静音窗竞态 | Phase 1 | [AppController.swift](Sources/AudioStage/App/AppController.swift)、[AudioPipelineCoordinator.swift](Sources/AudioStage/Audio/AudioPipelineCoordinator.swift) |
| 5 | RT 链路与 IIR 滤波器 `NaN / Inf` 熔断保护 | Phase 2 | [RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[MIMOConvolverEngine.swift](Sources/AudioStage/Audio/MIMOConvolverEngine.swift)、[SurroundHRTFEngine.swift](Sources/AudioStage/Audio/SurroundHRTFEngine.swift)、[Discrete71HRTFEngine.swift](Sources/AudioStage/Audio/Discrete71HRTFEngine.swift) |
| 6 | `LogStreamParser` 1970 / 2001 时间戳纪元混用 | Phase 1 | [AppleMusicStreamObserver.swift](Sources/AudioStage/Audio/AppleMusicStreamObserver.swift) |
| 7 | Atmos 7.1.4 正常 Wet 播放跳过冗余 12ch Downmix | Phase 2 | [RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift) |
| 8 | `88.2 / 96 kHz` 下 UPOLS 分区块长提升至 `512` | Phase 2 | [MIMOConvolverEngine.swift](Sources/AudioStage/Audio/MIMOConvolverEngine.swift) |
| 9 | 非活跃链或 Bypass 状态下切换 BRIR 免等 90 ms | Phase 2 | [AudioPipelineCoordinator.swift](Sources/AudioStage/Audio/AudioPipelineCoordinator.swift) |
| 10 | `liveMultichannelFlag` 翻转时自动刷新菜单栏指示 | Phase 3 | [RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[AppController.swift](Sources/AudioStage/App/AppController.swift) |
| 11 | 取消 `bootstrapTask` 时终止 `/usr/bin/log show` 子进程 | Phase 1 | [AppleMusicStreamObserver.swift](Sources/AudioStage/Audio/AppleMusicStreamObserver.swift) |
| 12 | `BRIRLibrary.resampleAndTrim` 循环排空重采样尾音 | Phase 2 | [BRIRLibrary.swift](Sources/AudioStage/Audio/BRIRLibrary.swift) |
| 13 | `VirtualReceiverManager` 清理、element 1/2 监听与 UID 重解析 | Phase 1 | [VirtualReceiverManager.swift](Sources/AudioStage/Audio/VirtualReceiverManager.swift) |
| 14 | AU `fullState` 迁至独立文件 + 崩溃失效监听 | Phase 2 | [AUStateStore.swift](Sources/AudioStage/AU/AUStateStore.swift)、[AUPluginManager.swift](Sources/AudioStage/AU/AUPluginManager.swift) |
| 15 | 菜单关闭时跳过全系统进程枚举与子菜单重建 | Phase 3 | [AppController.swift](Sources/AudioStage/App/AppController.swift)、[StatusBarController.swift](Sources/AudioStage/UI/StatusBarController.swift) |
| 16 | `ProcessHolder.appendAndEmitLines` 游标切片去 $O(n^2)$ | Phase 3 | [AppleMusicStreamObserver.swift](Sources/AudioStage/Audio/AppleMusicStreamObserver.swift) |
| 17 | 合并 `AppController` 重复 BRIR 切换逻辑与清理过期注释 | Phase 3 | [AppController.swift](Sources/AudioStage/App/AppController.swift)、[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[Discrete71HRTFEngine.swift](Sources/AudioStage/Audio/Discrete71HRTFEngine.swift) |
| 18 | 移除未使用的 `SwiftUI` 链接 + 新增核心单测 Target | Phase 3 | [Package.swift](Package.swift) |

## 三、分阶段实施细则

### Phase 1：实时线程安全与硬件兼容性修补（对应 #1, #2, #3, #4, #6, #11, #13）

1. **Stereo Capture 防复合声卡串麦**（[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)）
   - **成因**：Aggregate Device 中若物理输出设备自带麦克风输入流（如 USB 声卡/带麦耳麦），输入 `AudioBufferList` 的前段为麦克风，Process Tap 位于尾部；`readStereoInput` 与 `frameCount(of:)` 写死读取 `buffers[0]`（及 `buffers[1]`）。
   - **方案**：对齐 `readDiscrete12Input` 策略，根据 Process Tap 的预期立体声布局（尾部 1 个交错 2ch buffer 或尾部 2 个非交错 1ch buffer）从 `buffers` 尾部定位 Tap 输入流。
2. **BRIR Crossfade 生命周期与双原子顺序修复**（[AudioPipelineCoordinator.swift](Sources/AudioStage/Audio/AudioPipelineCoordinator.swift)、[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)）
   - **方案**：
     - 卸载旧 BRIR 引擎时改用 `Unmanaged.passRetained(oldEngine)`，在确认至少完成一次完整 IOProc 回调后再执行 `release()`，避免 Swift `-O` 跨 `await` 提前释放。
     - `waitForOneIOCallback()` 的超时上限改为根据当前采样率与缓冲帧数动态计算（至少覆盖 `2 × bufferDuration + 15 ms`）。
     - `renderStereoChain` 与 `renderMultichannelChain` 反转读取顺序为**先读 `incoming*BRIRPtr` 再读 `active*BRIRPtr`**，与 `commit*BRIRCrossfade`（先写 `active` 再清 `incoming`）形成无锁安全序。
3. **Pipeline 异步操作串行化**（[AppController.swift](Sources/AudioStage/App/AppController.swift)、[AudioPipelineCoordinator.swift](Sources/AudioStage/Audio/AudioPipelineCoordinator.swift)）
   - **方案**：在协调层引入轻量串行任务链（最新同类请求可合并/取消等待态，但不允许两条管线变更同时进入 `withRenderSuspendedSmooth`），彻底消除 `renderSuspendedFlag` 与 `masterMuteFlag` 竞态。
4. **`VirtualReceiverManager` 外置 USB DAC 兼容与生命周期清理**（[VirtualReceiverManager.swift](Sources/AudioStage/Audio/VirtualReceiverManager.swift)）
   - **方案**：`attachVolumeListeners` 同时注册 element `0 / 1 / 2`（兼容 `ADAM Audio D3V` 等将音量暴露在声道元素的 USB DAC）；`handleVirtualVolumeOrMuteChanged` 在物理设备 ID 失效时通过 `savedPhysicalOutputUID` 重新解析；`deinit` 补齐监听注销。
5. **`AppleMusicStreamObserver` 时间戳纪元统一与子进程清理**（[AppleMusicStreamObserver.swift](Sources/AudioStage/Audio/AppleMusicStreamObserver.swift)）
   - **方案**：`parseStartAudioQueue` 与 `handleFirstFrameWillRender` 的兜底时间戳统一改为 `Date().timeIntervalSince1970`；`bootstrapTask` 用 `withTaskCancellationHandler` 包装，取消时立即 `terminate()` 底层 `/usr/bin/log show` 进程。

**Phase 1 验收标准**：
- `swift build` Release 零警告通过；
- 独立 Swift 脚本验证高频并发触发 BRIR Swap / 采样率切换无死锁、无 UAF、交叉淡化接缝 `max |Δy|` 连续无毛刺；
- 实机验证 `External Headphones` 与 `ADAM Audio D3V` 音量镜像正常、热插拔与模式切换无咔哒声。

### Phase 2：零声学变动的 RT 性能与容错加固（对应 #5, #7, #8, #9, #12, #14）

1. **RT 链路 `NaN / Inf` 熔断**（[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[MIMOConvolverEngine.swift](Sources/AudioStage/Audio/MIMOConvolverEngine.swift)、[SurroundHRTFEngine.swift](Sources/AudioStage/Audio/SurroundHRTFEngine.swift)、[Discrete71HRTFEngine.swift](Sources/AudioStage/Audio/Discrete71HRTFEngine.swift)）
   - `softClipSample` 入口加 `guard x.isFinite else { return 0.0 }`；
   - 所有 IIR 滤波器去非正规化钳位改为 `(abs(y) >= 1e-20) ? y : 0.0`，防止 `NaN` 绕过 `< 1e-20` 永久锁死状态变量。
2. **Atmos 7.1.4 按需跳过冗余 12ch Downmix**（[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)）
   - `prepareDiscreteBypassReference` 仅在 `isDiscreteAtmos && (targetWet < 1.0 || wetProgress < 1.0)` 时执行。
3. **`88.2 / 96 kHz` 下 UPOLS 分区块长提升至 `512`**（[MIMOConvolverEngine.swift](Sources/AudioStage/Audio/MIMOConvolverEngine.swift)）
   - 将 `let block = (prepared.sampleRate >= 176_400.0) ? 512 : 256` 调整为 `>= 88_200.0 ? 512 : 256`，保持 0 额外延迟，分区数减半。
4. **非活跃链/Bypass 免等 90 ms & 重采样尾音排空**（[AudioPipelineCoordinator.swift](Sources/AudioStage/Audio/AudioPipelineCoordinator.swift)、[BRIRLibrary.swift](Sources/AudioStage/Audio/BRIRLibrary.swift)）
   - 当目标 BRIR 链未在当前回调中活跃渲染（或整体 Bypass）时直接原子提交，避免 90 ms 盲等；
   - `BRIRLibrary.resampleAndTrim` 改为循环调用 `AVAudioConverter.convert` 直到 `.endOfStream` 或输出 0 帧，完整保留重采样器尾部冲激响应。
5. **AU 状态独立落盘与进程崩溃恢复**（[AUStateStore.swift](Sources/AudioStage/AU/AUStateStore.swift)、[AUPluginManager.swift](Sources/AudioStage/AU/AUPluginManager.swift)）
   - 将 AU `fullState` 二进制 plist 迁移至 `~/Library/Application Support/AudioStage/PluginStates/<componentID>.plist`，保留一次性从 `UserDefaults.standard` 自动迁移逻辑，确保现有 `TMA-2 EQ Machine` 预设无缝延续；
   - 监听 `kAudioComponentInstanceInvalidationNotification`，若独立进程 AU 意外崩溃则立即旁路 AU、释放坏句柄并在菜单状态提示错误而非静默无声。

**Phase 2 验收标准（先跑独立 Swift 量化验证脚本再集成）**：
- `96 kHz` 下 `blockSize = 256` vs `512` 脉冲响应最大绝对误差 `< 1e-6`，响度漂移 `0.00 dB`，`96 kHz / 512 frames` 单次回调耗时占比 `< 15%`（预算 `5.33 ms`）；
- 注入 `NaN` / `Inf` 测试样本时输出归零且后续正常信号立即恢复，无滤波器锁死；
- 验证现有 `TMA-2 EQ Machine` 预设迁移后参数 100% 保留。

### Phase 3：菜单栏轻量化、状态同步与工程卫生（对应 #10, #15, #16, #17, #18）

1. **菜单按需刷新与实时 Atmos/Stereo 状态同步**（[AppController.swift](Sources/AudioStage/App/AppController.swift)、[StatusBarController.swift](Sources/AudioStage/UI/StatusBarController.swift)、[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)）
   - 菜单关闭时 `refreshUI()` 仅更新顶栏图标与透明度，彻底跳过 `CoreAudioHelpers.getAllAudioProcesses()` 遍历与子菜单重建，统一延迟到 `menuWillOpen` 时按需构建；
   - `liveMultichannelFlag` 翻转时触发主线程轻量回调，实时同步顶栏指示色与状态。
2. **代码整洁与测试基建**（[AppController.swift](Sources/AudioStage/App/AppController.swift)、[AppleMusicStreamObserver.swift](Sources/AudioStage/Audio/AppleMusicStreamObserver.swift)、[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[Discrete71HRTFEngine.swift](Sources/AudioStage/Audio/Discrete71HRTFEngine.swift)、[Package.swift](Package.swift)）
   - 抽离统一的 `swapBRIRSmooth(target:...)` 消除 `swapMusicBRIRSmooth` / `swapAtmosBRIRSmooth` 重复；
   - 修正 `RealtimeRenderEngine.swift` 与 `Discrete71HRTFEngine.swift` 过期注释；
   - `ProcessHolder.appendAndEmitLines` 改为 `firstIndex(of: 0x0A)` 单次游标切片；
   - 移除 [Package.swift](Package.swift) 未使用的 `SwiftUI` 链接，并新增最小 `testTarget` 守护 `BRIRLibrary` 声道映射、`SampleRateController` 采样率匹配、`LogStreamParser` 解析及 `MIMOConvolverEngine` 脉冲一致性。

### Phase 4：极简原生体验与渲染监测（定稿）

1. **开机自启（`Launch at Login`）**（[StatusBarController.swift](Sources/AudioStage/UI/StatusBarController.swift)、[AppController.swift](Sources/AudioStage/App/AppController.swift)）
   - 在 `Settings ▸` 子菜单增加 `Launch at Login`，基于原生 `SMAppService.mainApp` 实现，零第三方依赖。
2. **按输出设备记忆完整配置（Per-Device Profile）**（[PreferencesStore.swift](Sources/AudioStage/Persistence/PreferencesStore.swift)、[AppController.swift](Sources/AudioStage/App/AppController.swift)）
   - 延续“未启用设备默认 `Passthrough`”的克制策略；对每个已启用设备 UID 独立记忆并自动恢复：`AU Plugin`、`Stereo Layout / Engine / Room Tail / Center Focus`、`Atmos Engine / Room Tail` 与 `Output Gain`。
3. **零音质劣化 `Output Gain` 与静态干湿响度匹配**（[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[StatusBarController.swift](Sources/AudioStage/UI/StatusBarController.swift)）
   - **真实链路位置**：位于 Stage 2（AU 插件）之后、`-0.3 dBFS` 软限幅之前，仅作用于 Wet 链（Bypass 恒定 `0.0 dB` 原幅直通）。
   - **纯净度保障**：`0.0 dB` 时 RT 线程完全跳过乘法（Bit-Perfect Bypass）；非零时仅做纯 32-bit Float 单标量线性缩放（调节瞬间 15 ms 逐样本斜坡防拉链声，绝不引入动态压限、AGC、饱和或相位滤波）。
   - **交互与匹配**：`Settings ▸ Output Gain · 0.0 dB` 子菜单提供常用步进档位（`-6.0 dB` 至 `+6.0 dB`）、一键 `Match Dry Level`（基于 2 秒只读 Wet/Dry RMS 差值计算静态 dB 值并锁定）以及 `Reset · 0.0 dB`。
   - **量化验收**：独立 Swift 脚本验证 `0.0 dB` 残差严格为 `0.0`，非零时频响平坦度 `±0.000 dB`、THD+N 零增量、切档无跳变。
4. **菜单 Header 瘦身重设计**（[StatusBarController.swift](Sources/AudioStage/UI/StatusBarController.swift)、[AppController.swift](Sources/AudioStage/App/AppController.swift)）
   - **第 1 行**：左侧 `External Headphones · 96 kHz`；最右侧仅在近期触发 `-0.3 dBFS` 软限幅时显示极小橙红色 `Clip` 微标（平时完全隐藏）。
   - **第 2 行**：剥离与下方 `Open <Plugin>` 重复的插件名及 `Music - ` / `Atmos - ` 冗余前缀，保持高留白单行状态：
     - Stereo + BRIR：`Stereo · Surround 6.0 · Calypso Studio`
     - Atmos 7.1.4：`Atmos 7.1.4 · BBC Reference Studio`
     - Layout Off：`Stereo · EQ Only`
     - Bypassed：`Bypassed · Direct Output`
     - Standby：`Standby · Idle`
5. **`Signal Monitor` 迷你浮窗（方案 A + 方案 2B）**（新增 `SignalMonitorWindowController.swift`，联动 [RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[StatusBarController.swift](Sources/AudioStage/UI/StatusBarController.swift)）
   - **入口与窗口**：`Settings ▸ Signal Monitor ⌘M`；原生 AppKit 浮动 `NSPanel`（约 `300 × 116 pt`，Stereo 自动收窄至约 `92 pt`），**默认置顶**，标题栏右侧提供极简图钉按钮可手动取消置顶并记住偏好。
   - **零空闲开销**：窗口关闭时 UI 定时器销毁，RT 线程关闭 `telemetryEnabled` 原子开关跳过峰值扫描（`0.0%` 额外 CPU / `0` 额外唤醒），仅保留轻量 `clipCount` 计数供 Header 使用；窗口打开时主线程 20 Hz 无锁读取原子快照。
   - **4 行信息布局**（纯英文、`·` 分隔、零括号）：
     - **Row 1 · 真实渲染链路**：按真实 DSP 顺序展示活跃节点（如 `Tap · 7.1.4` → `BBC Reference` → `TMA-2 EQ` → `DAC`），右侧显示采样率与缓冲延迟（`48 kHz · 10.7 ms`）。
     - **Row 2 · 三组极简声道呼吸灯（方案 2B）**：Atmos 7.1.4 模式下分三组排列 12 枚圆角胶囊指示灯——前方 `L R C LFE`、环绕 `Ls Rs Lb Rb`、天空 `Tfl Tfr Trl Trr`（静音暗灰，有信号时按实测 RMS 平滑呼吸亮起，床层与天空色系轻区分）；Stereo 模式自动收起为 `L R` 两枚。
     - **Row 3 · 输出峰值与削波**：双声道纤细横向电平条 `Out L` / `Out R`（`-48` 至 `0 dBFS` 对数刻度 + Peak Hold 细线），右侧显示峰值 dBFS 与 `Clean` / `Clip · N`（点击清零）。
     - **Row 4 · 响度差与算力负载**：左侧 `Gain Delta · +0.6 dB`（只读短时 Wet/Dry RMS 差值，配合 `Output Gain` 使用）；右侧 `DSP Load · 4.2%`（实测 `processIO` 耗时占单次回调预算百分比，超过 `50%` 变橙预警）。

## 四、打包与安装 SOP（执行阶段遵循）

每个阶段验证通过后按固定流水线安装：
1. 执行 `./Scripts/build-app.sh` 编译打包；
2. 退出运行中的 `AudioStage` 进程，覆盖唯一副本 `/Applications/AudioStage.app`；
3. 立即删除仓库内 `build/` 目录，避免 Spotlight 或 TCC 权限分裂；
4. 重新启动 `/Applications/AudioStage.app`，核验版本号与 `pgrep` PID。

## 五、实机验证后的二次优化定稿（Phase 4.1）

基于 `v3.6.0` 本地首轮实机测试反馈与 `96 kHz` 本机真实 5 套 BRIR 只读定量实验（E1–E3），追加以下架构与交互定稿，严格遵循核心红线（零声学系数变动、零第三方依赖、RT 零分配零锁）：

### 1. Pre-EQ / Post-EQ 增益链路收口（混播响度一致 + 零削波）

- **实验依据（`96 kHz` · Apple Music Sound Check 开启工况）**：
  - Stereo 3 套 Music BRIR（`Auto Level ON`）稳态输出在 `-16.30 ~ -16.91 dBFS`（相对干声 `-0.30 ~ -0.91 dB`）。
  - Atmos 2 套 BRIR 在 `0 dB` Unity 时：`BBC Reference Studio` 相对 ITU 干声 `+0.49 dB`（与 Stereo 混播差仅 `-0.83 ~ +1.17 dB`），`ASH Cinema Room` 相对干声 `+1.58 dB` 且大鼓点峰值达 `+4.12 dBFS`（LFE 贡献 `+2.15 dB`）。
  - 现行默认 `Atmos Gain = +2 dB` 为历史遗留，在叠加 `+4 dB` 低频 EQ 时使 BBC 鼓点升至 `+1.35 dBFS` 触发削波；降回 `0 dB` 即降至 `-0.65 dBFS`（0 削波），若配合全局 `Output Gain = -3 dB` 则 Stereo/Atmos 混播差保持不变且峰值余量扩大至 `-3.65 dBFS`。
- **架构定稿**：
  1. **Pre-EQ · `Atmos Gain` 归位精准平衡推子**（[PreferencesStore.swift](Sources/AudioStage/Persistence/PreferencesStore.swift)、[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)、[AppController.swift](Sources/AudioStage/App/AppController.swift)）：
     - 档位重定为 **`-6 / -4 / -2 / 0 / +2 / +4 dB`**，默认值改为 **`0 dB`**；不保留旧版 `+2 dB` 兼容，切换新偏好键强制清零为 `0 dB` 让用户按新基准重新微调。
     - 将 `atmosGainRaw` 纳入 `DeviceAudioProfile` 按输出设备独立记忆（新键强制清零初始化）。
     - **从 `prepareDiscreteBypassReference` 中移除 `gAtmos` 乘数**：Bypass 始终输出纯净 `0 dB` ITU 干声，`Gain Delta` 如实反映 Wet 相对干声的真实增益差。
  2. **Post-EQ · 全局 `Output Gain` + 峰值防爆 `Match Dry Level`**：
     - `Output Gain` 默认保持 `0.0 dB`（bit-perfect 旁路），Stereo 与 Atmos 共享同一套输出裕量，混播不跳音量（推荐先在 Stereo 下用 `Match Dry Level` 定好全局 `Output Gain`，再切到 Atmos 用 `Atmos Gain` 补齐两路差值）。
     - `Match Dry Level` 测量期同步采集**软限幅前（pre-softclip）的真实湿声峰值** `rawWetPeak`，自动将计算结果钳位在 `maxSafeOutputGainDB = currentOutputGainDB + (-2.0 - rawWetPeakDB)` 以内，为 2 秒采样窗之外的强鼓点与混播切歌瞬态预留充足余量。
  3. **Clip 计数门限与 150 ms 去抖**：
     - `softClipSample` 保持 `-0.3 dBFS`（`0.966`）透明软保护不变；
     - `clipCountAtomic` 改为仅在未限幅样本达到 **`>= 0.995`（逼近 `0 dBFS` 真正过载）** 时触发，并增加 **150 ms 削波事件合并窗口**（单次鼓点只计 1 次，不再被 `96 kHz` 短回调放大成 100+）。

### 2. Signal Monitor 升级（自由缩放 + 类圆环绕声场 + 发光天空圆点 + 位置 L1 真实 LFE + 30 Hz 平滑阻尼）

- **自由缩放与视觉净化**（[SignalMonitorWindowController.swift](Sources/AudioStage/UI/SignalMonitorWindowController.swift)）：
  - `styleMask` 加入 `.resizable`，默认尺寸 **`408 × 228 pt`**，缩放范围 **`364 × 212 pt` ~ `680 × 300 pt`**，窗口帧记忆键升级为 `AudioStageSignalMonitorWindowV3`。
  - 彻底移除灰色卡片底色、外边框、大椭圆引导线与耳机图标，所有声道指示直接浮在原生窗口底色上，正中央仅保留极简 **`5.5 pt` 浅灰圆环 + 中心原点**。
  - **30 Hz VU 级平滑阻尼**：UI 刷新率提升至 `30 Hz`，2/12 声场微柱与发光圆点在归一化对数空间叠加非对称指数阻尼（`85 ms` 上升 / `280 ms` 柔和回落），彻底消除剧烈抖动，呈现细腻连贯的呼吸感（关闭窗口仍为 0% 空闲开销）。
- **Row 2 · 类圆环绕 7 柱 + 内圈 4 发光圆点 + 位置 L1 独立 `LFE` 总线**：
  - **外圈 Bed 7 声道（青绿 `.systemTeal` 竖向微柱）**：沿锁定长宽比（`rx ≤ 1.68 × ry`）的紧凑类圆环绕排布（`C` `0°`、`L/R` `±42°`、`Ls/Rs` `±90°`、`Lb/Rb` `±138°`），拉宽窗口不再压扁；自底向上填充 + 顶缘亮帽。
  - **内圈 Height 4 声道（固定底槽 + 同心光学呼吸圆点）**：位于中心四周 2×2 对称四角（`Tfl / Tfr / Trl / Trr`，`11–12.5 pt` 固定中性灰底槽提供 100% 满度参考），随响度由中心向外平滑生长 3 色标径向渐变亮青光球，高电平（`> 35%`）外缘浮现克制微光，彻底消除硬边台阶并在深浅模式下清晰区分响度。
  - **Stereo 模式**：隐藏右侧 LFE 列与分隔线，居中对称展示扎实 `L / R` 竖向微柱（高约 `60%`、宽 `13–15.5 pt`），中央极简听音原点相对双柱中线微向下移 `9 pt` 形成自然近场等边三角听音感。
  - **右侧独立栏（位置 L1 · `LFE` 总线）**：收敛至舞台有效高度约 `64%` 并垂直居中，`0.5 pt` 极细竖分隔线与 LFE 区块上下齐平，顶部 `120 Hz`、底部 `LFE`。
  - **真实滤波后 LFE 遥测**（[MIMOConvolverEngine.swift](Sources/AudioStage/Audio/MIMOConvolverEngine.swift)、[Discrete71HRTFEngine.swift](Sources/AudioStage/Audio/Discrete71HRTFEngine.swift)、[RealtimeRenderEngine.swift](Sources/AudioStage/Audio/RealtimeRenderEngine.swift)）：
    - `renderAtmos714` 与 `Discrete71HRTFEngine.render` 新增轻量可选参数 `measureLFE: Bool = false`，仅在 `telemetryEnabled == true` 时累加 **120 Hz 二阶 Butterworth LPF 之后** 的真实 LFE RMS 并写入 `lastFilteredLFERMS`（关闭浮窗时 0 额外指令，0 开销）。
