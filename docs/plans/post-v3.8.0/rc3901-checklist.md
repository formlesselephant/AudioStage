# v3.9.0 RC 1 · 候选暂缓安装

[进度](README.md) · [回归要求](validation.md) · [Beta 3 结论依据](research/beta33/README.md)。用户批准保留 −3.5 dB Headroom、−1 dBFS Sample Peak、2 ms 前瞻和原自适应释放，不新增过采样或按插件动态调节。批准 RC 1 验收，不代表通过或发布。

## 正确性

- `4dcc86c` 仅改 [FinalOutputTests.swift](../../../Tests/AudioStageTests/FinalOutputTests.swift)，生产代码仍为 `c6fdce3`。macOS 27.2.1 arm64、Swift 6.4.2、SDK 27.2。Release、ASan、TSan 各 128/128、18 suites，含音量与首信号、事务取消、路由日志、布局拒绝、AU 故障、异常浮点、最终峰值、旁路、分区和 BRIR。Surround 生命周期 24/24，staging 4/4。26.5 SDK typecheck 通过，已有 Sendable 等警告仍在；不代表 macOS 26 实机通过。
- `tapToOutputImpulseBudget` 经过生产 `processIO`，模拟原生 2ch 和 Atmos 16ch，左右 +0.25/−0.125，100 块预热，逐样本检查随后 12 块的峰位、两耳幅值、有限性及无重复，误差 <1e−5。3 率 × 3 调度 × 2 路径 × 4 状态 = 72 组通过。四态为无 BRIR 湿链、房间、房间+假 AU、两者在位的稳定 Bypass。无房间 Atmos 为无内建 mixer 的降级路径。另有系统 AUDelay 的旧尾音与重置回归，不以该效果的延迟参数冒充插件算法延迟。

| 采样率 | 整分区帧 | 固定 300 帧调度 D | 未知量子 D | 限制器 L | 整分区房间+假 AU 湿链总帧 |
|---|---:|---:|---:|---:|---:|
| 48 kHz | 256 | 252 | 255 | 95 | 305 |
| 96 kHz | 512 | 508 | 511 | 191 | 401 |
| 192 kHz | 512 | 508 | 511 | 383 | 593 |

整分区 D=0，变帧按 128/300/512/192/480 循环。无房间 Wet 为 L，合成房间 Wet 为 D+137+L，假 AU 额外 73 帧，不对宿主报告。稳定 Stereo Bypass 为 0，Atmos Bypass 为 D+L。137 是合成声学直达，不是给所有房间加 137 帧。真实 ZL EQ 报告与实测差、HAL 安全偏移、硬件和端到端声学延迟未知。未加载用户插件、读音乐或操作设备。

## 实时和性能：未通过

- WMO 优化 IR 的 `processIO` 直接调用点同 Beta 2.3：semaphore_signal 6，Swift retain/release 各 2、bridge 各 1，未检出直接 objc_msgSend、malloc、swift_allocObject、AudioUnitReset、os_unfair_lock_lock、pthread_mutex_lock；不代表传递调用零 ARC 或零分配。
- 九套官方隔离副本摘要通过，整分区 17,367,040 字节与 Beta 2.3 相同，SHA-256 `b22f0b449d3e7e39cbf2de032d7335b2e0774a63117c89cf79265820a776a16b`。混合 108 组最大误差 4.284084e−08。新编译 Aligned/Mixed/Park 三个探针可执行摘要分别与 Beta 2.3 相同。用同一离线 12 活动声道、Cinema Hall/Wide Full、无 AU 夹具，CLOCK_UPTIME_RAW 包围 processIO，串行测量，非 HAL 实时调度；本机临时证据 `.build/rc3901/`。
- 首三轮 3,210 次中 2 次超预算，均 192/512 双链。各轮最大中位/P95/P99/最大 µs：96/512 稳态 300/306/311/344、双链 580/640/1219/1219；192/512 稳态 524/597/1357/2126、双链 968/1431/3150/3639。补充 16/4720（192/256 双链 14、192/300 双链 2）；Park 1/7280（普通 192/512 双链，旁路专项 0/6210）。
- 再按 512、256、300 顺序串行五轮，48 kHz 实际为 256、256、300。合计 2323/18500 超时，48/96/192 分别 2/4950、56/5800、2265/7750。192/512 双链各轮 3、76、75、91、105 次，共 350/850；96/512 稳态 1/600。另前台串行三轮主力配置 48/96/192 各 0/990、5/990、218/1230；96 的 5 次均在第二轮监测与双链，192 双链 209/510。不能用首轮或较快单次覆盖后续异常。
- 接交流电，查询未见系统热告警，不排除调度、频率、持续负载或其他因素。无生产差异，不能宣称新代码退化，也不能据此断言实际设备爆音。建议下一步先比较空闲冷态和连续测量，区分线程 CPU 时间与墙钟、调度及同负载对照，未定位前不改分区、硬件帧长、尾长或音质。

## 路由与候选

多次只读核对：默认 BlackHole 16ch 96 kHz，系统扬声器 96 kHz，其他活动输出计数 0；保存来源 `allSystemAudio`，标准 `route-recovery.json` 不存在。来源偏好不代表当前图，系统扬声器不证明原设备。`RouteRecoveryStore.restore()` 遇缺记录不写 HAL，不能证明退出会恢复原物理设备；无法区分用户选择与异常残留。未退出、接管或切回任何设备。等待确认路由意图及性能复查，不能按普通已接管流程安装。

- 本地 3.9.0/390.0.8，arm64 ad-hoc，minos 26.0 / SDK 27.2。主工作区 `build/candidates/AudioStage-v3.9.0-rc1-arm64.zip` SHA-256 `f4873fe56296bfad0a1e9052571de00c6161b4f844d50a575d6aec8895934940`，执行 `7350bc5c3e1d2c3070e79863e98329070dd05cc4a3cfaadc1241aa1a1d054e02`。
- 实际安装版备份 `build/backups/AudioStage-v3.9.0-390.0.7-before-390rc1.zip` SHA-256 `11927443a56eaf055b9391c9b07f21818c26f1d9ccee8fe822832a8c0f6cb34f`，执行 `b645cb89a40633e42496d4d09d7d4f6996b4f704180f0d4675e9a6d84a837598`。两包解压验签及内容比对通过，已清理本次临时应用副本。仍运行 Beta 2.3，PID 39859。未通过安装门槛，未进入 RC 2 或发布。
