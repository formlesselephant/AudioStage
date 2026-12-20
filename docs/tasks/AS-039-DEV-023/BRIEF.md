# AS-039-DEV-023 r1 · P03 一次读取失败与恢复

Ready，C 槽，遵循 [G0E](../RC3_G0E_RULES.md)。W `AS-039-DEV-023-r1`，固定 C `d712972e92f5f924293ccf4dd699e929d9fd6b46`。FILTER=`TransientStateReadTests`。仅可改 `Sources/AudioStage/AU/AUStateStore.swift` 中原文件读取的最小依赖注入及新建 `Tests/AudioStageTests/TransientStateReadTests.swift`。可读 C 的 Persistence/PreferencesStore、AU/AUPluginManager 调用点；预注册后可 git show `5a52ea97409c7b584dbbbbf2db8abb7b32eb11cd:Tests/AudioStageTests/IndependentStoreValidationTests.swift`，不运行。

- 线上默认文件读、错误吞吐、删除与写序不得变化。显式测试初始化才替换底层读动作；可对指定测试路径一次抛出合成 IO 错误，其余转发原读，给路径类别、调用序号和次数。禁止通过权限、链接或外部路径造故障。独立检查点直接解析专属目录中原件，不走注入 getter。存储只能使用显式合成根、内存 StoreValues，不能初始化真实 AU。
- 分开：正常缺失→初次存与再存、已有设备值健康更新、结构损坏、一次读错后不保存直接重试、一次读错后模拟工厂态保存再重开、全局迁移源一次读错再试。分辨旧键、全局/设备文件、标志及实体值。每次先核原件存在与可读，错误实际消费后立即核字节，再分别看后续保存和独立重建。判断原件保留和正常可写不能二选一。不得把主动调用 save 当作真实插件自动保存；Void 不能证明调用者已收到拒绝。交回可用与不可用边界，禁止新增磁盘格式、修复或业务状态。
