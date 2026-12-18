# AudioStage 开发手册 · SOP v2.0

[接力入口](../../AGENTS.md) · [开发与验证](ENGINEERING_SOP.md) · [安装与发布](RELEASE_SOP.md) · [当前路线图](../plans/post-v3.8.0/README.md)

本版替代旧手册的开发、安装和发布规定。历史设计、旧参数和体验目标不是当前验收结果。约定由 AI 负责工程与本机交付，用户负责产品选择、实际体验与发布授权。进度只在路线图和阶段记录维护，流程只在两份 SOP 维护。

## 工程取舍优先级

目标是建立一条简单、稳定、可验证的音频主链。方案发生冲突时，按以下顺序取舍：

**听觉安全 > 内存安全 > 声音正确性 > 路由可靠性 > 声音连续性 > 功耗 > 极限性能。**

- 不用理想浮点模型代替真实硬件行为。区分用户意图、软件请求值和设备实际回读；模拟验证不能替代真机证据。
- 不让优化本身成为新的复杂性和可靠性负担。先测常用场景的收益，再评估新增状态、边界条件和维护成本。收益不明确时优先保留简单路径。
- 不为降低工作量牺牲底层正确性。可以缩小专项优化范围，但不能放弃缓冲区边界、资源生命周期和输出保护。优先级用于比较合格方案，不是允许跳过安全检查。

## 产品和安全边界

- 唯一系统目标：macOS 27，以用户当前 Mac 实测验收。自 RC3.1 起最低部署版本为 27.0，使用本机当前 27.x SDK，可直接选用 27 原生公开 API。若确需更高小版本，按实际 API 要求调整并记录，不把 SDK 版本直接当作最低版本。不为 macOS 26 及更早系统维护兼容分支、视觉回退或测试矩阵；设备能力、音频安全与辅助功能检查照常保留。历史制品按实际构建记录。
- Apple Silicon arm64、Swift 6 严格并发、Apple 原生框架、零第三方 SwiftPM 依赖。菜单栏应用，无 Dock 主窗口或独立守护进程。支持仅用 Command Line Tools 构建。
- 物理设备按 UID 记忆，未启用不接管。Route B：Stereo 原生 Process Tap；Atmos 捕获指向 BlackHole 16ch 的流，后者只是虚拟输出载体，不能作为输入子设备。禁止麦克风采集、权限和橙点。退出应恢复原物理输出，必须实际验证，不能承诺任何故障下都成功。
- 音量镜像到物理 DAC，禁止重复数字衰减。已启用设备每次新连接及首信号前核验音量，逐声道只降不升，写入上限 66%，量化回读最多 68%，不代表安全声压。无法核验则维持渲染静音，仅明确确认可放行本次连接。区分静音、主元素和左右元素能力。设备 ID 可复用，写前核身份与读值，写后回读。
- 保护 `~/Library/Application Support/AudioStage/` 下的 BRIRs、Personal、Presets、Raw、配置和插件状态。未经专项授权不得改写、删除或覆盖用户 WAV。只用临时副本或合成数据，生产预设和个人资产隔离。当前正式预设 9 套，发布按已审核清单，不按数量推断身份。

## 模块地图与当前实现基线

路径相对 [Sources/AudioStage](../../Sources/AudioStage)。以下介绍 v3.8.0 至 RC1 的实现，不是未来调音决定。

| 模块 | 职责与边界 |
|---|---|
| App | AudioStageApp 管单实例和退出；AppController 编排偏好、路由、恢复、异步操作。Apple Music 日志只是提示，不是硬件真值 |
| Audio 控制面 | AudioPipelineCoordinator 协调启停与切换，PipelineHardware 隔离 HAL；Tap、Aggregate、虚拟接收器、设备监听与变频各自管理句柄和状态 |
| Audio 实时面 | RealtimeRenderEngine 执行 IOProc；RC1 RenderGate 控制会话与单读者准入，RenderSlot 保活并延迟退役，RenderEvents 合并事件 |
| Layer 1 | BRIRLibrary 加载、内存中置校准；MIMOConvolverEngine 使用 Accelerate UPOLS、双耳共享输入频谱、独立链历史和 DC/Nyquist 特殊处理；另有内置 HRTF 与 BS2B。当前 Center Focus 5:3、Surround 恒功率 |
| Layer 2 | AUPluginManager 管空间化后 AU；AUStateStore 按物理 UID 和插件 ID 隔离 fullState。编辑窗口缓存不代表允许提前卸载 DSP |
| Stage 3 | 标称 2 ms 前瞻、立体声联动、−1 dBFS Sample Peak 限制器及 Auto Clip Guard；Signal Monitor 目标 30 Hz。不是 True Peak 保证，Atmos Dry 混合与实际延迟仍待验收 |
| UI 与持久化 | StatusBarController、PluginWindowController、SignalMonitorWindowController、PreferencesStore；状态与渲染解耦，空闲功耗必须实测 |

## 不可破坏的工程原则

1. 宿主 IOProc 调用链不堆分配、不等待锁、不切 Actor、不做 Objective-C 派发、日志、文件 I/O 或资源析构。提前分配。HAL、AU、转换器回调核实非隔离构造与执行上下文，避免继承 MainActor。不能用 unchecked Sendable 掩盖竞态。
2. 最后一次真实读者退出后才允许释放。保留 Tap 不等于允许重配 AU 或 BRIR；超时、淡化完成、裸指针交换都不是退役证据。控制面保留强所有者，停机失败保留可恢复状态。
3. 路由事务应在成功、失败、取消时都可追溯；支持格式时间轴应连续、延迟可解释、最终输出安全。未通过项列在[验证矩阵](../plans/post-v3.8.0/validation.md)，不要将目标写成已保证。
4. 原生质感是长期产品要求。菜单、面板、警告及插件宿主窗口优先采用当前 macOS 的系统组件、布局、材质与交互，让系统决定 Liquid Glass 的适用位置和辅助功能降级，不仿制玻璃。修复性能或功能问题不得默默降低原生一致性。应用纯英文，说明优先使用 `·` 而非括号。任何新听感、默认值及交互决策，包括研究后决定维持现状，分别回填[声学研究](../plans/post-v3.8.0/research/audio.md)与[界面研究](../plans/post-v3.8.0/research/ui.md)，由用户定案。

参考：[声学校准](ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md) · [BRIR 制作](BRIR_PRODUCTION_SPEC.md) · [完整指南](../guides/COMPLETE_USER_GUIDE_CN.md)。常用复测设备包括 External Headphones、ADAM D3V、USB DAC、内建扬声器；典型 AU 为 AIAIAI TMA-2 EQ Machine。以现场可用设备为准。
