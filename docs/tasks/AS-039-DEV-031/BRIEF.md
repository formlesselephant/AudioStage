# AS-039-DEV-031 r1 · P02 恢复账本 · G1-A

仅按 D 的 `docs/tasks/RC3_G1.md` 与直接委托，W inode 51369423。独写 W `Sources/AudioStage/Audio/RouteRecoveryStore.swift`、新增 `Tests/AudioStageTests/RouteLeaseTests.swift`，FILTER=`RouteLeaseTests`。可按需在 W 只读 Git 对象 `5307383229bbbc3b95c3692e8779bdbce7ad30e3:Tests/AudioStageTests/LateRouteClaimTests.swift`。用显式临时根和假输出，测试独立私有夹具，不共享测试文件。

修复接管刚受理仍读到原端便丢账、恢复未确认或迟到导致重复抢写。保留现有交易、阶段和旧档兼容。请求、受理、落定、写后新读分开；仅可证应用接管且原端可安全恢复才自动恢复，未知不盲写、不永久重抢，尊重明确外选，preparing 不授权，原端暂失或失败后可恢复。用户不会手选 BlackHole，不猜扬声器。不能以多读一次或只保留永不恢复的记录通过。保留同步成功、显式放权、无账、恢复写失败与重试正控。若同观测不能判来源，明确给调用者安全停止/提示的结果，不造硬件保证。保持已有调用可编译，交接必要的管理器接入点；不改其他文件。
