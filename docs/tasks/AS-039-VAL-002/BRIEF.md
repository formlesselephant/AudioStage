# AS-039-VAL-002 / r1 · 档案与迁移原件保护

**Ready，未委托。** [共同规则](../VALIDATION_RULES.md)与[执行合同](../VAL_EXECUTION.md)均必读。A 槽，`R=/private/tmp/AS-039-VAL-002-r1-44316a7`，唯一 G=`storage`。原 V2 场景 1。不得加载真实 AU 或配置。

- 可导出 `AU/{AUStateStore,AUPluginManager}`、`Persistence/PreferencesStore`、`App/AppController`、`Audio/BRIRLibrary`（仅档案依赖值类型）。测试参考 `AudioStageTests.swift`、`SafetyTests.swift`。只取存取、迁移、档案应用与保存、必要的 restore/save 调用点。去掉标准默认值及目录发现，注入可重建内存键值表和显式 state 子目录。仅允许该目录内合成 plist、JSON；读写失败用指定 IO 点返回错误，不改权限或系统。保留序列化、路径派生、删除与标记原逻辑。
- 旧默认键唯一合成 blob，全局及设备写双失败、仅一端失败两种、均成功。实际走 `loadState → loadLegacyGlobalState → saveState`，记每步键、字节摘要、迁移标志和写结果。丢弃所有瞬时状态后复开、解除失败再试；无可靠可恢复副本时原件不丢、不误标，B 不继承 A。单看第一次返回值不算恢复。
- 双 UID 正常 JSON 对照、损坏其中一条但字典仍为合法 JSON、整体不可解码、确实不存在。走 `applyDeviceProfileIfNeeded` 及随后的增益保存，分别快照；不可读原件与无关 UID 不得被空表或新档覆盖。另令已有设备 plist 首读失败后恢复写入，比较缺文件、正常及损坏输入。以假单元区分工厂与保存态，保留原 `restoreState` 与 `saveCurrentStateNow` 路径。区分仅返回 nil、实际覆盖和恢复失败。
- 交付每条首次不可逆变化、复开结果及原方法边界。存储结论不外推到 Wet 或真实迁移。无修复授权。
