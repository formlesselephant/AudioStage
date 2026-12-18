# 03 · 路由、设备、采样率、待机与恢复

[总览](README.md) · 候选 B / v3.9.0 · 60–100 分钟 · **未开始** · 依赖 [02 的退役协议](02-realtime.md)

目标：每次请求最终留下完整可用的路由，或可验证的安全恢复状态。以下为工程提案；等待时长、切换听感和用户提示分别见 [A4](research/audio.md)、[U3](research/ui.md)。行号相对 v3.8.0 `Sources/AudioStage/`。

## S3.1 唯一目标状态与事务入口 · P0-04 / P2-01 / P2-02

`App/AppController.swift:7–290,1108–1253,1344–1700,1887–2018`；`Audio/AudioPipelineCoordinator.swift:393–404,437–444,447–662,709–778`；`Audio/ProcessTapManager.swift:51–57`。

**必须先重放的竞态**：当前 48 kHz → A 要 96，进入淡出 → B 要 48，取消 A，看到旧硬件仍为 48 且 IOProc 尚运行，决定不重连 → A 内部独立 Task 仍停 IOProc、毁 Aggregate、保留 `.muted` Tap → 外层发现取消直接返回。此时显示 running 不代表有音频。MainActor 跨 `await` 可重入，取消不是事务回滚。

```mermaid
flowchart LR
    E["事件"] --> D["最新目标"] --> P["差异计划"] --> T["串行事务"] --> V["回读与验证"]
    V -->|"成功"| C["提交实际状态"]
    V -->|"失败"| R["安全恢复"]
    C -->|"目标有更新"| P
    R -->|"重新核对"| P
```

- [ ] 将 UI、HAL、Apple Music、待机和唤醒统一转成事件。`RouteStateMachine` 计算目标；现有 Coordinator 可演进为唯一 `PipelineTransitionCoordinator`；`RouteRecoveryStore` 管理接管记录。`AppController` 负责装配，不因行数整体重写。
- [ ] 目标至少包含物理 UID、启用/旁路/待机意图、来源与 TapTarget、Atmos/Stereo、目标采样率、插件和 BRIR 配置代号。实际状态来自存活性、已读回采样率、Tap/聚合/IOProc、虚拟输出所有权、资源会话与最后提交版本。
- [ ] 比较全部维度，执行最小变更。允许合并未开始的目标；破坏性操作后禁止因 `isCancelled` 裸返回，必须完成提交或回滚。`await` 后复查 generation，事件设 dirty 而不丢弃。失败重试有界，避免硬件失联时忙循环。
- [ ] `running` 有有效消费者；未运行不留无人消费的静音 Tap；退出/失败不留由本应用接管却无人消费的 BlackHole。待机若需保留虚拟输出必须专门验证唤醒与丢帧风险，不能默认安全。

## S3.2 Tap 身份与 ABL 安全 · P0-05

`Audio/AggregateDeviceManager.swift:12–29`；`Audio/RealtimeRenderEngine.swift:776–780,2009–2148`。帧数取首个 ≥12ch，实际输入却取首个 ≥8ch；平面回退猜最后 16 个 Buffer。混合输入探针已读到错误值，长度不同另有越界风险。

- [ ] 控制线程用 Tap 实际格式、Aggregate stream map 和子设备身份建立不可变 `InputLayout`；同一布局驱动声道映射与帧数。格式变化重建；不能只改比较符号。评估并真机核实 `kAudioDevicePropertyIOProcStreamUsage` 屏蔽非目标物理输入，考虑禁用后 `mData == nil`。
- [ ] 检查 Buffer 数、交错/平面、通道、字节数、指针、各平面可读帧、输出可写帧与最大容量；无唯一映射或失配时安全清零输出并通过非 RT 恢复，不能猜另一个物理源。禁止以麦克风输入做 fallback。
- [ ] 模拟 8+16、16+8、多个同宽流、不同长度、平面缺失、nil、零帧和变长。物理 0.3、Tap 0.1 时稳定旁路应为 0.1；真机多输入 USB 声卡和耳麦验证无非目标信号、无麦克风请求和橙点。历史 [静音排查](../PLAN_ATMOS_SILENCE.md) 仅参考分段定位，不照搬输入接管步骤。

## S3.3 采样率与捕获范围独立仲裁 · P1-12 / P1-13 / P1-21

- `App/AppController.swift:1108–1177,1224–1251,1425–1427,1541–1543,1591–1638,1691–1693`；`Audio/AudioSourceCatalog.swift:146–179`。仲裁返回 true 只表示已排任务，硬件同率也要重算排除通话与 Selected Apps 的进程列表。未授权设备不写音量/采样率；明确区分 Enable、Full Passthrough、Bypass、Standby。Full Passthrough 的自动变频策略若需改变，单独确认。
- `Audio/AppleMusicStreamObserver.swift:11–72,108–161,358–368,424–507`；`App/AppController.swift:1256–1334`。HAL 读回决定硬件现实；PCM 多声道活动证明有多声道内容，不单凭 `channels > 2` 认定 Atmos。日志仅用于预判及安静开头，带条目身份、时效与失效路径。后台解析历史和实时事件，不把历史队列当成当前曲目。
- [ ] 同率新开 Zoom/Discord、指定应用新 helper、48→96→192→44.1→96、外部变频期间拔线、早到/迟到事件、日志缺失或乱序、gapless/AutoMix、静音片头。基于不同系统版本的脱敏 fixture 测试；无真实样本时标记未测。目标是最后一次意图生效而不是固定执行五次变频。

## S3.4 虚拟输出恢复与待机 · P1-14 / P1-15

`Audio/VirtualReceiverManager.swift:197–217,255–310`；`App/AppController.swift:56–65,1344–1421,1591–1607,1949–1988`；`App/AudioStageApp.swift:30–55`；`Audio/AudioSystemMonitor.swift:193–231,427–438`。

- [ ] 写系统默认输出前持久化原物理 UID、目标虚拟 UID、generation、接管意图与进度。成功后读回；恢复成功再清记录。失败留 `recoveryPending`，按 UID 重新解析，不复用失效设备 ID。重建失败也走回滚。
- [ ] 区分用户本来就使用 BlackHole、应用接管、用户随后手动改到另一设备。证据不足不覆盖用户选择；原设备缺失时的替代输出和提示需确认，不能擅自转到扬声器。SIGKILL/断电无法保证立即恢复，只能在后续启动核验。
- [ ] 区分 enteringStandby 和 standby；淡出前后验证目标，旧停止任务不能停止新会话。测新进程监听防抖、首段音频丢失及唤醒延迟。休眠、HAL 重启后重新验证设备、监听器、Tap 与时钟。Atmos 待机所有权与首音取舍列入 A4。

## 验收与回退

- [ ] 假 HAL 在创建 Tap、创建 Aggregate、注册、启动、停止、默认输出写入和回读各点注入失败；验证资源计数、静音 Tap、路由、配置、重试次数与新旧 generation。覆盖 A→B→A、待机中唤醒、设备 ID 重用、重启后恢复、用户主动覆盖。
- [ ] 经授权执行 [真机清单](validation.md)，首轮低电平、关闭 AU，逐项加回；记录真实信号而非只看菜单。恢复原输出与设置，未通过时停在安全状态。涉及对话框/状态显示不自行定案。

下一阶段：[04 · DSP 正确性](04-dsp.md)
