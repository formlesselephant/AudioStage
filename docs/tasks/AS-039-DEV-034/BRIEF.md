# AS-039-DEV-034 r1 · P05 一致测量与保护事件 · G1-D

仅按 D 的 `docs/tasks/RC3_G1.md` 与直接委托，W inode 51371148。独写 W `Sources/AudioStage/Audio/RealtimeRenderEngine.swift`、可选新文件 `Sources/AudioStage/Audio/MatchPublication.swift`、新增 `Tests/AudioStageTests/MatchPublicationTests.swift`，FILTER=`MatchPublicationTests`。只读 Git 参考 `6b61f74bbd8a167c327e0510bea15c65fb5d0e3f` 的同名测试与渲染器变更（仅取证，不留分步探针）。

修复同窗统计混组、旧在途块跨 cancel/begin 污染或取消新窗，兼顾迟到 Guard 不能消费新意图。绑定实际生产者与完整结果，允许拒绝不完整快照，不允许恒拒绝。先列读写时序、并发正确性和 RT 成本再采用最小协议。不加 RT 锁、等待、自旋、分配、日志、析构、探针或临时回调。保持现有调用可编译，交接控制面要调用的失效/消费接口；不改增益范围、限制器、音色、UI 或其他模块。用真实离线 processIO、可控假块与独立数学对照，含有效完整新窗、旧块跨窗和取消；两块 +2.9 而非混组 +11.5 的原理不能丢。不要只测理想模型或依赖随机线程调度。宿主及协调器另接。须等主会话另发 G1-D 窗口再构建，准备阶段正常推进。
