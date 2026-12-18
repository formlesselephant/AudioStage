# 03 · 路由、设备、采样率、待机与恢复

[总览](README.md) · 候选 B / v3.9.0 · 原估 60–100 分钟 · **离线实施记录见文末，进度与授权见总览** · 依赖 [02 的退役协议](02-realtime.md)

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

## 本轮离线实施证据

沿用本页原编号。聊天细分的 S3.0–S3.6 是执行顺序，不另设第二套进度表。原清单涉及真机或整机状态机的项目不因组件测试通过而勾选。

- **事务与退出** `1da31e0`、`efd818e`、`e2646f9`：保留 Tap 且 IOProc 已停时原状态仍是 running，失败用例现通过。`RouteTransactions` 合并未开始的变频与重连意图，`RoutePlan` 独立比较设备、实际速率、Tap 目标和模式，区分没有 Tap 的暂停、等待和待机。Coordinator 内记录停机后的 revision，进入破坏性步骤后仍收尾；同步重启取得新版本后旧任务不能提交。待机计时器绑定版本，在淡出后复查活跃性。假时钟验证 48→96 写入中收到 48、设备 ID 复用、超时只能报告实际速率。10,000 个排队意图合并测试不是 10,000 次物理变频。
- **输出与输入** `49f2851`、`b50ee06`、`e2646f9`：RC1 代码上的左右 256/128 帧模拟越界有独立修复提交，建议在下一次 RC 交付前回移并重新验收。`TapInputLayout` 在注册前取得 Tap 格式、物理和 Aggregate 输入流配置，仅接受在单物理子设备、单 Tap 构成下可唯一匹配的布局。RT 统一检查指针、字节、帧数与映射；不一致时清零，按会话发一次事件由控制面停机。模拟 8+16 和 16+8，物理 0.3、Tap 0.1，实际 processIO 稳定旁路都为 0.1。异长、nil、缺失平面、同宽歧义和无效布局退役均有用例。
- **兼容性阻塞**：未实测 HAL 是否按该配置暴露 Tap，不能从宽度推断同宽流归属。当前遇到 2+2、16+16 等同宽组合拒绝建图，可能影响双向 USB DAC 或耳麦。先在授权环境只核对布局元数据与实际映射，再决定是否支持额外布局；未启用 IOProcStreamUsage，不能改回猜首个或末个流。未验证橙点、真实失联与启动过渡中的空缓冲行为。
- **Music 提示** `754203b`：合成夹具复现并修正乱序旧记录覆盖、同一队列重新启动未清预排条目、多声道 PCM 被直接标作 Atmos。保留原 gapless 测试；日志仍仅做提示。未采集真实日志。不同系统版本、AutoMix、日志缺失、提示过期及历史回放的时效策略仍需真实脱敏样本；未重写日志服务。
- **恢复** `466b5aa`：写默认输出前以原子替换方式保存原始 UID、虚拟 UID、事务 UUID 和阶段。仅准备意图不能证明已经接管；有写入证据且默认仍是对应虚拟设备时，仅尝试原 UID。失败保留记录，用户切走则放弃所有权；无权属记录不猜选内建扬声器。临时目录和假输出覆盖重启、设备缺失、读写失败、用户抢先选择及重复请求。物理设备消失后如何提示、Atmos 待机保留虚拟输出及首音取舍仍待 A4/U3，不能保证系统自身不会自动切换输出。

### 验收命令与限制

在独立工作区运行 `swift test -c release`，及独立 `--scratch-path .build/asan --sanitize=address` 和 `--scratch-path .build/tsan --sanitize=thread` 两组 Debug 测试，均追加 `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`。含 [S4.0](04-dsp.md) 研究夹具，三组各 56/56，9 个 suite。`swift build -c release --arch arm64` 和 `git diff --check` 通过。CLT 链接搜索目录警告仍在。初次离线混合输入夹具未先关闭 gate，预条件拦截；已修正测试顺序，保留生产断言。

按 S2 的优化 IR 方式复核：移除 `allSatisfy` 迭代器与时间戳 flags 数组引起的两处类型初始化调用后，processIO 函数体仍有两对 Swift retain/release、一对布局数组 bridge retain/release、三个 semaphore_signal 调用点；布局由控制面跨渲染保活。不能据此保证所有路径零分配或得出功耗结论。未重新测量整链延迟分位数。本轮没有运行第二份应用、真实 AU、路由或设备故障实验。AppController 仍有同步事件入口，不把局部串行化等同于全状态机整机验收。

下一阶段：[04 · DSP 正确性](04-dsp.md)
