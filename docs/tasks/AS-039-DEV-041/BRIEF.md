# AS-039-DEV-041 r1 · G1-J · 控制器档案与 AU 保存接线

遵守 RC3_G1.md 共同约定，唯 W 基线 C 为 `8005b729512c1250cb376c9f3a8b3bcf15123fa9`，inode 51418672。G1-J 仅本人前台 Release -j 1，FILTER=ProfileHandoffTests。独占 W Sources/AudioStage/App/AppController.swift 中档案与 AU 存储调用者、Tests/AudioStageTests/ProfileHandoffTests.swift；D 仅本人 r1 两份交接。036、039 已释放。不得改接收器、时钟、路由恢复、增益算法或 P04 插件选择策略。禁止真实 AppController、AU、设备、用户偏好或服务。用最小可离线调用的生产判据和内存替身，不仿造完整宿主。

把 readDeviceProfile、saveDeviceProfile、AUPluginManager 的 Bool、hasUnsavedState、stateError 接到真实控制器。仅已确认活动 UID 可写，严禁 fallback 当前设备或写到另一档；坏读不得自动建档或复制前档，显式重读成功才可恢复。保存失败能显示英文错误并保留原归属重试，拒绝破坏性切换，不能让旧块用于新目标；不要阻碍明确停用、释放或退出。校准未决、读错不放行 Wet，允许用户明确选 None，已分设备有效副本与正常保存重开可用。只在安全停图时应用，异步回调核 UID/实例时效。不新增界面、格式或重构调度。仅状态提示，不把读失败丢成成功。危险或必要扩权即时停报。交付标出与路由控制器接线交界，主会话随后串接。