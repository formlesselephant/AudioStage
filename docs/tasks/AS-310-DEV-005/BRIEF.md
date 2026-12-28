# AS-310-DEV-005 r1 · 双房间与整链准备

直接派发范围归档，不是新委托。开发基线 `3ab4be0db1f88ab34ac392c424898ca6cc36a2bc`，隔离树 `active/v310/AS-310-DEV-005-r1`。用户对房间候选、整链就绪、失败撤销与阶段收口后评估换任答「同意，开始吧」。仅在内存中以合成 IR、假 AU 和模拟输出验证，不读个人素材、不装应用、不放音、不动设备、路由、硬件音量或用户配置。无真实发布切换、磁盘迁移或 UI。

T099 独写 `App/PresetRooms.swift`，T100 独写 `PresetRoomsTests.swift`，不看实现先定失败预期。AS-LEAD-01 负责 `App/PresetChain.swift`、`App/PresetSession.swift`、`AU/AUPluginManager.swift` 与 `AURequestRecoveryTests.swift` 串联，并在 T099 停写后补两项房间校验。T101 复核链与错误出口、T102 复核房间及 DSP 对照、T103 独立纠偏四问。子任务 LOAD-0，主会话 LOAD-2 单作业、独立构建及临时目录，定向 Release。只读小节材料直接裁剪，按每份直接委托限定路径。

出口：Music 和 Atmos 任一必需槽位不符均不得就绪；None 与缺失分开。过期、保护失效、检查点冲突不能发布，旧链未被摘除、错误不得冒充新请求的结果。准备期间不授予切换、存档或写硬件权限。验收后先评估换任，不自动移交或派发实际切换。