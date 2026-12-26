# AS-039-DEV-040 r1 · G1-I · 路由恢复结果接线

AS-LEAD-01 指名，RC3_G1.md 共同约定适用，唯 W 基线 C 为 `742b2a48eb14cef2fb2b92b8c619e788a545267b`，inode 51411988；本人 G1-I 私有前台 Release -j 1，FILTER=ReceiverSafetyTests。仅写 W Sources/AudioStage/Audio/VirtualReceiverManager.swift 与 Tests/AudioStageTests/ReceiverSafetyTests.swift；D 只写本人 r1 交接。只用注入模拟，禁真实设备、服务和应用。控制器由主会话后接，不改账本或其他文件。

用户只允许标准 BlackHole 16ch、身份可证且原物理端可安全恢复才自动恢复；不抢用户外选，不为本人手选 BlackHole 设计。最小接通已合入的 RouteRecoveryStore.restoreOutcome / relinquishOutcome，实际管理器在启动、激活失败、释放及重查时记录并暴露未决、明确拒绝与未知，未解决不准新接管或把系统回落当已恢复，保留清晰的事件重查和显式放权入口，避免同一恢复反复写。核旧账本恢复目标，不能把同名虚拟端或未知身份当 DAC；不必为未知自动找替代。保持控制器当前编译，尽快交接宿主应调用的 API 和时机。复用现有测试假端补能判错的反例及正常对照。不要改音量或待机策略、扩大状态机或引入新持久化格式。