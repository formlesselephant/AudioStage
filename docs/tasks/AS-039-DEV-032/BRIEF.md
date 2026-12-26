# AS-039-DEV-032 r1 · P03 原件保全 · G1-B

仅按 D 的 `docs/tasks/RC3_G1.md` 与直接委托，W inode 51369998。独写 W `Sources/AudioStage/AU/AUStateStore.swift`、`Sources/AudioStage/Persistence/PreferencesStore.swift`、新增 `Tests/AudioStageTests/ProfileIntegrityTests.swift` 和可选 `Tests/AudioStageTests/IsolatedFixture.swift`，FILTER=`ProfileIntegrityTests`。可用只读 Git 对照 `d712972e92f5f924293ccf4dd699e929d9fd6b46` 的上述两源和 IsolatedFixture.swift（已核等价 StoreValues 注入），`5307383229bbbc3b95c3692e8779bdbce7ad30e3:Tests/AudioStageTests/ProfilePreservationTests.swift`，不取其他历史材料。

保留旧格式和健康读写。档案整表不存在、有效、坏档和读写失败可辨；不丢相邻 UID 及未知成员，坏表不能被当作空表覆盖，故障解除能再存。AU 迁移仅在确认有可恢复副本后清相应旧键，失败不误标；不能因一次暂读错或损坏回写工厂态，读错后即使下次可读也不能直接用错误状态覆盖。验证旧键、字节、标记、重开、解除后重试，区分全局与设备、保留原件与可证归属。归属不明不静默转给其他设备，不自创新格式或迁移政策。提供调用者可辨读/写结果并保留现行调用可编译，注明宿主必须消费处；不改音量保护、管理器、AppController。只用内存键值和独占合成根，禁 suite/defaults。
