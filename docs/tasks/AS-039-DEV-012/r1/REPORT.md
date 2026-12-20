# AS-039-DEV-012 r1 · P05 Guard

E3 本轮合成红测：六份独立初态在不同意图变更后仍交付旧 trim；只证明当前引擎未作废、返回值无代际信息，不证明宿主已经误写或真实发生率。

## 输入及复验

D development/v3.9.0 HEAD 58864582b70764a8e8d0a6b9343a6db02f8a04e5；基线 4cb1a1b22c89e5ed9cce7bf2754654192d2edae8 至 D HEAD、索引和工作区限定路径前后无差异。W AudioStage-g0b-012 / rc3/g0b-012 与 D 共库，初始干净，HEAD=C 717149b7f4c4d73fcec53e1f54248f88bdb13787；父为基线，仅增 IsolatedFixture.swift，Sources、Tests、模板对象符合 G0B，模板 3.8.0/1。初核时全局 status 与工作树列表显示无关路径及分支元数据，未打开他人成果，未读取历史报告。

- W 唯一未跟踪测试 Tests/AudioStageTests/GuardIntentBoundaryTests.swift，SHA-256 90c9e09484e64dec7659831fb088e68c8f16fa155e32b59fb2bc42114b5ca2e9。
- B=W/.build/g0b，原始 B/evidence/run-1.log，SHA-256 05c1b7b1fcc26232217222f2c0a0b5b4b10b99a27d7a69e72901a812d743e76d。
- 复验入口：获授权后按 [G0B](../../RC3_G0B.md) 唯一完整命令块及隔离前置条件，SUITE=GuardIntentBoundaryTests，umask 077，八个本人 0700 私有目录，TMPDIR=AUDIOSTAGE_TEST_TMP=B/tmp。实际一次 `swift test -c release -j 1` 加上述合同全部参数，仅 Swift Testing 2403，构建成功，1 suite / 1 test，退出 1，无重试。不要覆盖本轮日志。

## 证据与反证

`GuardIntentBoundaryTests.pendingTrimMustNotCrossIntentBoundaries()`，19 个新引擎，主线程顺序执行。96 kHz / 512 帧交错 Stereo，默认空间关闭，增益先于 setSampleRate，门打开后挂票 2。块 1 双声道常数 0.125，输出全零且 authorizeVolume(2) 成功；块 2 输入 0.75 × 线性增益 2，原始湿峰 1.5 超 limiter 0.8912509，实际淡入后输出峰 0.030534502，GR −4.5218253 dB，clipCount 0，非 backstop 触发。按 RealtimeRenderEngine.swift:734–740、1382–1410 推断，初始冷却零，块 2 首次触发时起算 57600 帧；没有读取私有状态或测试冷却到期。除旁路对照，块 2 后无输入。

- 日志 90–104：7/7 对照成立。正控首消费 3.5218253 dB，再取 0；低峰 0.125 × 2 时 GR 0、峰 0.008565068；关 Guard、0 dB 增益配 1.5 输入仍有相同超阈 GR，三项均无 trim。关门排空后 setSampleRate 全重置、旁路后再送 9 块 0.125 至稳定干声均取 0。重设相同增益 2 仍保留正事件。
- 日志 105–122：先消费再变更，每种 2/2 先得 3.5218253，后取 0。与目标使用相同序列、不同实例，目标从不预取。
- 日志 123 起：先变更再取，目标增益 2→1.25、重新挂票 4、Guard 关→开各 2/2 返回 3.5218253 而非 0。六处问题均为测试 120:17 `stale == 0`，没有对照或发现失败。改变的是目标，不声称平滑后增益已到位。

## 判据边界

E2：RealtimeRenderEngine.swift:171–174、427–445、501–505 仅写票、开关或目标，消费交换清零只返回 Float；旁路另清 pending。AudioPipelineCoordinator.swift:74–101 转发；AppController.swift:404–430 消费后检查当前运行态、旁路、AU 故障、开关、正增益和 excess，再计算步长。由此不能从 Float 区分事件属于哪个目标、票或 Guard 周期。红测假设这些变更要求隔断旧意图且当前无标签接口应拒交；若由宿主负责或引入代际令牌，需在实际消费决策层复核拒绝旧代且保留同代，不能把本测试当宿主持久化证据。未测异步通知、竞态、真实设备、AU、应用、偏好或听感。

LOAD-2 C 前台已退出，无后台工作，窗口释放。仅保留 W 测试及隔离构建证据和 D 本人交接；未动生产、暂存或提交。回退可由负责人不集成该测试，复核前保留 W/B。

FROZEN AS-039-DEV-012 r1 717149b7f4c4d73fcec53e1f54248f88bdb13787
